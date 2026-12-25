use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::File;
use std::hash::{BuildHasherDefault, Hasher};
use std::io::{BufReader, BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::sync_channel;
use std::sync::Mutex;

pub static THREADS: std::sync::LazyLock<usize> = std::sync::LazyLock::new(|| {
    ["THREADS", "RAYON_NUM_THREADS"].iter().find_map(|k| std::env::var(k).ok()?.parse().ok()).unwrap_or(4)
});

#[derive(Default, Clone, Copy)]
pub struct Fx(u64);
impl Hasher for Fx {
    fn finish(&self) -> u64 {
        let mut h = self.0;
        h ^= h >> 32;
        h = h.wrapping_mul(0x9E37_79B9_7F4A_7C15);
        h ^ (h >> 29)
    }
    fn write(&mut self, bytes: &[u8]) {
        for c in bytes.chunks(8) {
            let mut b = [0u8; 8];
            b[..c.len()].copy_from_slice(c);
            self.write_u64(u64::from_le_bytes(b));
        }
    }
    fn write_u8(&mut self, n: u8) { self.write_u64(n as u64) }
    fn write_u32(&mut self, n: u32) { self.write_u64(n as u64) }
    fn write_usize(&mut self, n: usize) { self.write_u64(n as u64) }
    fn write_u64(&mut self, n: u64) { self.0 = (self.0.rotate_left(5) ^ n).wrapping_mul(0x517c_c1b7_2722_0a95) }
}
pub type Map<K, V> = HashMap<K, V, BuildHasherDefault<Fx>>;
pub type Set<K> = HashSet<K, BuildHasherDefault<Fx>>;

/// FNV-1a with a final mix. The held-out split depends on it: never change it.
pub fn stable_hash(s: &str) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in s.bytes() { h = (h ^ b as u64).wrapping_mul(0x100_0000_01b3) }
    h ^= h >> 33;
    h = h.wrapping_mul(0xff51_afd7_ed55_8ccd);
    h ^ (h >> 33)
}

pub fn corpora() -> PathBuf {
    std::env::var("CORPORA").map(PathBuf::from).unwrap_or_else(|_| {
        PathBuf::from(std::env::var("HOME").unwrap()).join("projects/umlaut-corpora")
    })
}
pub fn work(lang: &str) -> PathBuf { corpora().join("work").join(lang) }

pub fn create(path: &Path) -> BufWriter<File> {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    BufWriter::with_capacity(1 << 20, File::create(path).unwrap_or_else(|e| panic!("{}: {e}", path.display())))
}

/// `out.tmp` renamed into place, so an interrupted run never leaves a half-written table behind.
pub fn write_atomic(path: &Path, body: impl FnOnce(&mut BufWriter<File>)) {
    let tmp = path.with_extension("tmp");
    let mut w = create(&tmp);
    body(&mut w);
    w.flush().unwrap();
    std::fs::rename(&tmp, path).unwrap();
}

/// A checkpoint `<name>.<stamp>.bin`: the stamp covers everything the content depends on, so a
/// finished one is reused after a crash and a stale one is replaced.
pub fn checkpoint(dir: &Path, name: &str, stamp: u64, make: impl FnOnce(&Path)) -> PathBuf {
    let path = dir.join(format!("{name}.{stamp:016x}.bin"));
    if !path.exists() {
        make(&path);
        let prefix = format!("{name}.");
        for e in std::fs::read_dir(dir).unwrap().flatten() {
            let n = e.file_name().to_string_lossy().to_string();
            if n.starts_with(&prefix) && n.ends_with(".bin") && e.path() != path { std::fs::remove_file(e.path()).unwrap() }
        }
    } else { println!("{} is up to date", path.display()) }
    path
}

/// Size and modification time stand in for the content of the big text files.
pub fn file_stamp(path: &Path) -> String {
    let m = std::fs::metadata(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    format!("{}:{:?}", m.len(), m.modified().unwrap())
}

pub fn read_text(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

pub fn read_latin1(path: &Path) -> String {
    std::fs::read(path).unwrap_or_else(|e| panic!("{}: {e}", path.display())).iter().map(|&b| b as char).collect()
}

pub fn list(path: &Path) -> impl Iterator<Item = String> {
    let text = read_text(path);
    text.lines().map(|l| l.split('#').next().unwrap().trim().to_string()).filter(|l| !l.is_empty()).collect::<Vec<_>>().into_iter()
}

pub fn data_dir() -> PathBuf { PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("data") }

struct Piped(Child, BufReader<std::process::ChildStdout>);
impl Read for Piped {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> { self.1.read(buf) }
}
impl Drop for Piped {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// Decompresses with the system tools. A truncated archive simply ends early.
pub fn open(path: &Path) -> Box<dyn Read + Send> {
    let tool = match path.extension().and_then(|e| e.to_str()) {
        Some("gz") => "gzip",
        Some("bz2") => "bzip2",
        Some("zst") => "zstd",
        _ => return Box::new(File::open(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))),
    };
    let mut child = Command::new(tool).arg("-dc").arg(path).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().unwrap();
    let out = child.stdout.take().unwrap();
    Box::new(Piped(child, BufReader::with_capacity(1 << 20, out)))
}

/// Splits a stream into blocks of whole lines, runs `work` on them in parallel and hands the
/// results to `sink` in the order of the input, so every run gives the same output.
pub fn par_blocks<T: Send>(
    mut input: impl Read + Send, block: usize, threads: usize,
    work: impl Fn(&str) -> T + Sync, mut sink: impl FnMut(T),
) {
    let (send_in, recv_in) = sync_channel::<(usize, Vec<u8>)>(threads * 2);
    let (send_out, recv_out) = sync_channel::<(usize, T)>(threads * 2);
    let recv_in = Mutex::new(recv_in);
    let work = &work;
    std::thread::scope(|s| {
        s.spawn(move || {
            let (mut rest, mut index) = (Vec::new(), 0);
            loop {
                let mut buf = std::mem::take(&mut rest);
                let have = buf.len();
                let n = (&mut input).take((block.max(have + 1) - have) as u64).read_to_end(&mut buf).unwrap_or(0);
                if n == 0 { break }
                match buf.iter().rposition(|&b| b == b'\n') {
                    Some(p) => { rest = buf.split_off(p + 1); }
                    None => { rest = buf; continue }
                }
                if send_in.send((index, buf)).is_err() { break }
                index += 1;
            }
        });
        for _ in 0..threads {
            let (recv_in, send_out) = (&recv_in, send_out.clone());
            s.spawn(move || loop {
                let Ok((i, buf)) = recv_in.lock().unwrap().recv() else { break };
                let out = work(&String::from_utf8_lossy(&buf));
                if send_out.send((i, out)).is_err() { break }
            });
        }
        drop(send_out);
        let (mut next, mut waiting) = (0, BTreeMap::new());
        for (i, r) in recv_out {
            waiting.insert(i, r);
            while let Some(r) = waiting.remove(&next) { sink(r); next += 1 }
        }
    });
}
