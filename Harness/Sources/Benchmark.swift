import UIKit

/// A keyboard to measure. Knows nothing of its views, so that another implementation can be
/// measured with the same file.
@MainActor
protocol BenchmarkSubject {
    /// Builds the whole keyboard view, ready to be laid out in `size`.
    init(size: CGSize)
    var view: UIView { get }
    /// The view that takes the keys' touches.
    var keys: UIView { get }
    func center(of key: String) -> CGPoint?
    func setShift(_ on: Bool)
    func setSymbols(_ on: Bool)
    func show(words: [String])
    func openEmoji()
}

/// `--bench`: measures on the main thread and prints one line per number. Times include what the
/// commit to the render server costs the main thread; the render server's own work is not in them.
final class BenchmarkViewController<Subject: BenchmarkSubject>: UIViewController {
    private final class Touch: UITouch {
        var point = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { point }
        override var timestamp: TimeInterval { CACurrentMediaTime() }
    }

    private var subject: Subject!
    private var link: CADisplayLink?
    private var steps: [() -> Void] = []

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.backgroundColor = .systemGray5
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.run() }
    }

    private func time(_ body: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        body()
        view.layoutIfNeeded()
        CATransaction.flush()
        return (CACurrentMediaTime() - start) * 1000
    }

    private func report(_ name: String, _ value: Double, _ unit: String = "ms") {
        print("bench", name, String(format: "%.3f", value), unit)
    }

    private func build() -> Subject {
        let size = CGSize(width: view.bounds.width, height: 294)
        let subject = Subject(size: size)
        subject.view.frame = CGRect(x: 0, y: view.bounds.height - size.height, width: size.width, height: size.height)
        view.addSubview(subject.view)
        return subject
    }

    private func run() {
        let memory = Self.footprint()
        let start = CACurrentMediaTime()
        subject = build()
        let built = CACurrentMediaTime()
        view.layoutIfNeeded()
        let laidOut = CACurrentMediaTime()
        CATransaction.flush()
        let shown = CACurrentMediaTime()
        report("first build", (shown - start) * 1000)
        report("first build, views", (built - start) * 1000)
        report("first build, layout and drawing", (laidOut - built) * 1000)
        report("first build, commit", (shown - laidOut) * 1000)
        report("memory of the keyboard", Self.footprint() - memory, "MB")
        report("views", Double(Self.views(subject.view)), "")
        report("layers", Double(Self.layers(subject.view.layer)), "")
        subject.view.removeFromSuperview()
        report("second build", time { subject = build() })

        let letters = "diewohnungistfastfertigundwirziehenbald".map(String.init)
        var began: [Double] = [], ended: [Double] = [], bare: [Double] = []
        for i in 0..<400 {
            let touch = Touch()
            steps.append { [self] in
                touch.point = subject.center(of: letters[i % letters.count])!
                let start = CACurrentMediaTime()
                began.append(time {
                    subject.keys.touchesBegan([touch], with: nil)
                    bare.append((CACurrentMediaTime() - start) * 1000)
                })
            }
            steps.append {}
            steps.append { [self] in ended.append(time { subject.keys.touchesEnded([touch], with: nil) }) }
            steps.append {}
        }
        steps.append { [self] in
            report("first press", began[0] + ended[0])
            began.removeFirst(40); ended.removeFirst(40); bare.removeFirst(40)
            report("began, median", Self.quantile(began, 0.5))
            report("began, 95 %", Self.quantile(began, 0.95))
            report("began without commit, median", Self.quantile(bare, 0.5))
            report("ended, median", Self.quantile(ended, 0.5))
            report("ended, 95 %", Self.quantile(ended, 0.95))
            report("began + ended, median", Self.quantile(zip(began, ended).map(+), 0.5))
        }
        repeated("shift", 40) { [self] in subject.setShift($0 % 2 == 0) }
        repeated("words", 100) { [self] i in subject.show(words: ["Wohnung\(i)", "Wohnungen", "wohnt\(i % 7)"]) }
        repeated("layer switch", 20) { [self] in subject.setSymbols($0 % 2 == 0) }
        steps.append { [self] in
            let memory = Self.footprint()
            report("open emoji", time { subject.openEmoji() })
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                report("memory of the emoji panel", Self.footprint() - memory, "MB")
                print("bench done")
                exit(0)
            }
        }
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    /// The first run separately: that is the one that draws what is not cached yet.
    private func repeated(_ name: String, _ count: Int, _ body: @escaping (Int) -> Void) {
        var times: [Double] = []
        for i in 0..<count { steps.append { [self] in times.append(time { body(i) }) } }
        steps.append { [self] in
            report("\(name), first", times[0])
            report("\(name), median", Self.quantile(Array(times.dropFirst(2)), 0.5))
        }
    }

    @objc private func tick() {
        guard !steps.isEmpty else { link?.invalidate(); return }
        steps.removeFirst()()
    }

    private static func quantile(_ values: [Double], _ q: Double) -> Double {
        values.sorted()[min(values.count - 1, Int(Double(values.count) * q))]
    }

    private static func views(_ view: UIView) -> Int { 1 + view.subviews.map(views).reduce(0, +) }
    private static func layers(_ layer: CALayer) -> Int { 1 + (layer.sublayers ?? []).map(layers).reduce(0, +) }

    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Double(info.phys_footprint) / 1_048_576
    }
}
