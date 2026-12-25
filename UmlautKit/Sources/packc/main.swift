import Foundation
import UmlautLanguage
import UmlautLayout

let arguments = CommandLine.arguments
guard arguments.count == 4, let language = KeyboardLanguage(rawValue: arguments[1]) else {
    FileHandle.standardError.write(Data("usage: packc <de|en> <tsv directory> <output.umlp>\n".utf8))
    exit(64)
}
let source = try PackSource(directory: URL(fileURLWithPath: arguments[2]), language: language)
let data = try PackWriter.data(for: source)
try data.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
let pack = try LanguagePack(contentsOf: URL(fileURLWithPath: arguments[3]))
print("\(arguments[3]): \(data.count / 1_000_000) MB, \(pack.wordCount) words, \(pack.bigramCount) bigrams, \(pack.trigramCount) trigrams, \(pack.nodeCount) nodes, \(pack.modifierCount) modifiers")
