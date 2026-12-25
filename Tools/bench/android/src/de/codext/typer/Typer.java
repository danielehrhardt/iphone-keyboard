package de.codext.typer;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Intent;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * Types touches on whatever keyboard is on: am instrument -w -e set a-normal -e keyboard gboard …/.Typer
 * Reads <files>/<set>.taps and <files>/<keyboard>.keys (name<TAB>centre x<TAB>centre y, in pixels),
 * writes intended<TAB>typed to <files>/<set>.<keyboard>. Same rhythm as KeyboardComparisonUITests:
 * a touch every 90 ms, held for 45.
 */
public class Typer extends Instrumentation {
    private Bundle args;

    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); args = arguments; start(); }

    @Override public void onStart() {
        String result;
        try { result = play(); } catch (Throwable t) { StringWriter w = new StringWriter(); t.printStackTrace(new PrintWriter(w)); result = "ERROR " + w; }
        Bundle b = new Bundle(); b.putString("stream", result + "\n"); finish(Activity.RESULT_OK, b);
    }

    private String play() throws Exception {
        File dir = getTargetContext().getExternalFilesDir(null);
        String set = args.getString("set"), keyboard = args.getString("keyboard");
        long interval = Long.parseLong(args.getString("interval", "90")), hold = Long.parseLong(args.getString("hold", "45"));
        int limit = Integer.parseInt(args.getString("limit", "100000"));
        Map<String, float[]> keys = new HashMap<>();
        for (String line : lines(new File(dir, keyboard + ".keys"))) { String[] f = line.split("\t"); keys.put(f[0], new float[] {Float.parseFloat(f[1]), Float.parseFloat(f[2])}); }
        float pitchX = keys.get("w")[0] - keys.get("q")[0], pitchY = keys.get("a")[1] - keys.get("q")[1];
        open();
        if (set.endsWith("glides")) return glides(dir, set, keyboard);
        StringBuilder out = new StringBuilder(); int n = 0;
        for (String line : lines(new File(dir, set + ".taps"))) {
            if (n++ >= limit) break;
            String[] parts = line.split("\t");
            List<float[]> points = new ArrayList<>();
            for (String touch : parts[1].split(" ")) {
                String[] f = touch.split(",");
                float[] key = keys.get(f[0]);
                if (key == null) throw new IllegalStateException("no key " + f[0]);
                points.add(new float[] {key[0] + Float.parseFloat(f[1]) * pitchX, key[1] + Float.parseFloat(f[2]) * pitchY});
            }
            points.add(keys.get("_"));
            // A stalled emulator turns a tap into a long press: type such a sentence again.
            for (int attempt = 0; ; attempt++) {
                worst = 0;
                tap(points, interval, hold);
                if (worst <= 40 || attempt == 9) break;
                repeats++;
                SystemClock.sleep(2000);
                open();
            }
            slowest = Math.max(slowest, worst);
            SystemClock.sleep(700);
            out.append(parts[0]).append('\t').append(text().replace('\n', ' ').trim()).append('\n');
            write(new File(dir, set + "." + keyboard), out);
            open();
        }
        return "DONE " + keyboard + " " + set + ": " + (limit < n ? limit : n) + " sentences, " + repeats + " repeats, worst delay left " + slowest + " ms";
    }

    /** <set>: sentence<TAB>x,y,ms x,y,ms …|x,y,ms …, a word between the bars, in this keyboard's pixels. */
    private String glides(File dir, String set, String keyboard) throws Exception {
        int limit = Integer.parseInt(args.getString("limit", "100000")), n = 0;
        StringBuilder out = new StringBuilder();
        UiAutomation ui = getUiAutomation();
        for (String line : lines(new File(dir, set))) {
            if (n++ >= limit) break;
            String[] parts = line.split("\t"), words = parts[1].split("\\|");
            for (int attempt = 0; ; attempt++) {
                worst = 0;
                long start = SystemClock.uptimeMillis() + 20;
                for (String word : words) {
                    String[] samples = word.split(" ");
                    long down = start; float[] p = null; long time = start;
                    for (int i = 0; i < samples.length; i++) {
                        String[] f = samples[i].split(",");
                        p = new float[] {Float.parseFloat(f[0]), Float.parseFloat(f[1])};
                        time = down + Long.parseLong(f[2]);
                        long late = SystemClock.uptimeMillis() - time;
                        if (late < 0) SystemClock.sleep(-late); else worst = Math.max(worst, late);
                        send(ui, i == 0 ? MotionEvent.ACTION_DOWN : MotionEvent.ACTION_MOVE, down, time, p);
                    }
                    send(ui, MotionEvent.ACTION_UP, down, time + 8, p);
                    start = time + 358;
                }
                if (worst <= 200 || attempt == 9) break;
                repeats++;
                SystemClock.sleep(2000);
                open();
            }
            slowest = Math.max(slowest, worst);
            SystemClock.sleep(900);
            out.append(parts[0]).append('\t').append(text().replace('\n', ' ').trim()).append('\n');
            write(new File(dir, set + "." + keyboard), out);
            open();
        }
        return "DONE " + keyboard + " " + set + ": " + n + " sentences, " + repeats + " repeats, worst delay left " + slowest + " ms";
    }

    /** A fresh empty field for every sentence, so that a stray tap costs only its own. */
    private void open() {
        Intent i = new Intent(getTargetContext(), Field.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        startActivitySync(i);
        SystemClock.sleep(1100);
    }

    private String text() {
        final String[] t = new String[1];
        runOnMainSync(() -> t[0] = Field.field.getText().toString());
        return t[0];
    }

    private long worst = 0, slowest = 0;
    private int repeats = 0;

    private void tap(List<float[]> points, long interval, long hold) {
        UiAutomation ui = getUiAutomation();
        long start = SystemClock.uptimeMillis() + 20;
        for (int i = 0; i < points.size(); i++) {
            float[] p = points.get(i);
            long down = start + i * interval;
            long late = SystemClock.uptimeMillis() - down;
            if (late < 0) SystemClock.sleep(-late); else worst = Math.max(worst, late);
            send(ui, MotionEvent.ACTION_DOWN, down, down, p);
            long wait = down + hold - SystemClock.uptimeMillis();
            if (wait > 0) SystemClock.sleep(wait); else worst = Math.max(worst, -wait);
            send(ui, MotionEvent.ACTION_UP, down, down + hold, p);
        }
    }

    private static void send(UiAutomation ui, int action, long down, long time, float[] p) {
        MotionEvent e = MotionEvent.obtain(down, time, action, p[0], p[1], 0);
        e.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        ui.injectInputEvent(e, false);
        e.recycle();
    }

    private static List<String> lines(File f) throws IOException {
        List<String> all = new ArrayList<>();
        try (BufferedReader r = new BufferedReader(new InputStreamReader(new FileInputStream(f), StandardCharsets.UTF_8))) {
            for (String l; (l = r.readLine()) != null; ) if (!l.isEmpty()) all.add(l);
        }
        return all;
    }

    private static void write(File f, CharSequence s) throws IOException {
        try (Writer w = new OutputStreamWriter(new FileOutputStream(f), StandardCharsets.UTF_8)) { w.append(s); }
    }
}
