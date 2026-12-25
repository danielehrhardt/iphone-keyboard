import Foundation

/// What the launch arguments ask the playground to show, e.g. `--dark --press e --strip „hal“,hallo,Halle`.
struct Pose {
    var isBenchmark = false
    var isDark = false
    /// Strong colours behind the keyboard, to judge the material.
    var isColourful = false
    var layer: String?
    var shift: String?
    /// A key with a finger on it; it stays there, so keys with alternates open them.
    var press: String?
    /// Letters a finger keeps gliding over.
    var glide: String?
    var trackpad = false
    var strip: [String]?
    var panel: String?
    var search: String?
    var landscape = false
    var returnLabel: String?
    var assistant = false
    var accent: String?
    var needsGlobe = false
    var text = "Das ist "

    init(_ arguments: [String]) {
        var i = arguments.makeIterator()
        _ = i.next()
        while let argument = i.next() {
            switch argument {
            case "--bench": isBenchmark = true
            case "--dark": isDark = true
            case "--colourful": isColourful = true
            case "--layer": layer = i.next()
            case "--shift": shift = i.next()
            case "--press": press = i.next()
            case "--glide": glide = i.next()
            case "--trackpad": trackpad = true
            case "--strip": strip = i.next()?.split(separator: ",").map(String.init)
            case "--panel": panel = i.next()
            case "--search": search = i.next()
            case "--landscape": landscape = true
            case "--return": returnLabel = i.next()
            case "--assistant": assistant = true
            case "--accent": accent = i.next()
            case "--globe": needsGlobe = true
            case "--text": text = i.next() ?? text
            default: break
            }
        }
    }
}
