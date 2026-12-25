import Foundation

/// The sentences of the typing test: messages as people send them.
enum TypingTexts: String, CaseIterable, Identifiable {
    case german, mixed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .german: "Deutsch"
        case .mixed: "Deutsch und Englisch"
        }
    }

    var sentences: [String] {
        switch self {
        case .german: Self.germanSentences
        case .mixed: Self.mixedSentences
        }
    }

    static let germanSentences = [
        "Kommst du heute Abend noch vorbei oder wird es zu spät?",
        "Ich bin in zehn Minuten da, such schon mal einen Parkplatz.",
        "Kannst du bitte noch Brot und Käse mitbringen?",
        "Die Bahn hat wieder Verspätung, ich schaffe den Anschluss nicht.",
        "Danke für die schöne Zeit, das müssen wir bald wiederholen!",
        "Weißt du noch, wie das Café an der Ecke heißt?",
        "Ich habe den Schlüssel unter die Fußmatte gelegt.",
        "Morgen soll es regnen, nimm lieber einen Schirm mit.",
        "Wir treffen uns um acht vor dem Kino, die Karten habe ich schon.",
        "Der Termin beim Zahnarzt wurde auf Donnerstag verschoben.",
        "Ruf mich bitte kurz an, wenn du wach bist.",
        "Das Paket liegt bei den Nachbarn im dritten Stock.",
        "Ich muss heute länger arbeiten, fangt ruhig ohne mich an.",
        "Hast du die Rechnung für den Strom schon überwiesen?",
        "Am Wochenende fahren wir in die Berge, willst du mit?",
        "Meine Güte, war das heute ein langer Tag.",
        "Schick mir bitte die Adresse, ich finde sie nicht mehr.",
        "Ich glaube, ich habe meine Kopfhörer bei dir vergessen.",
        "Im Kühlschrank ist noch Suppe, die muss heute weg.",
        "Wann fängt die Besprechung morgen eigentlich an?",
        "Gute Besserung, und ruh dich am Wochenende richtig aus!",
        "Die Kleine schläft endlich, jetzt trinke ich erst mal einen Tee.",
        "Wir könnten auch einfach zu Hause bleiben und etwas kochen.",
        "Ich drücke dir ganz fest die Daumen für die Prüfung!",
        "Der Aufzug ist kaputt, du musst leider die Treppe nehmen.",
        "Habt ihr am Samstag schon etwas vor?",
        "Vergiss nicht, die Blumen zu gießen, solange wir weg sind.",
        "Das klingt gut, aber ich muss erst in den Kalender schauen.",
        "Bring warme Sachen mit, abends wird es auf dem Balkon kühl.",
        "Ich stehe im Stau und komme ungefähr eine halbe Stunde später.",
        "Der Film war viel besser, als ich erwartet hatte.",
        "Könntest du mich am Sonntag vom Flughafen abholen?",
        "Für den Geburtstagskuchen fehlen noch Eier und Zucker.",
        "Das Fußballspiel fällt aus, der Platz ist zu nass.",
        "Ich schreibe dir später, mein Akku ist fast leer.",
        "Lass uns nächste Woche in Ruhe darüber reden.",
        "Der Hund hat schon wieder einen Schuh gefressen.",
        "Wie war dein erster Arbeitstag, sind die Kollegen nett?",
        "Ich habe das Rezept gefunden, es lag ganz unten in der Schublade.",
        "Frohe Weihnachten und einen guten Rutsch ins neue Jahr!",
    ]

    static let mixedSentences = [
        "Das Meeting ist auf Freitag verschoben, check bitte deinen Kalender.",
        "Ich bin gerade im Call und melde mich in zehn Minuten.",
        "Sorry, ich habe deine Nachricht total übersehen!",
        "Der Link geht nicht mehr, can you send it again?",
        "Lass uns morgen zusammen essen, I really need a break.",
        "Das Update ist live, bitte einmal testen und Feedback geben.",
        "Never mind, ich habe den Fehler schon gefunden.",
        "Die Party war nice, aber viel zu laut für mich.",
        "Ich schaue mir das Video heute Abend an, sounds interesting.",
        "Die Tickets sind gebucht, see you at the airport!",
        "Let me know, ob du am Wochenende Zeit hast.",
        "Der Workshop war super, the slides are in the shared folder.",
        "Kein Stress, take your time und melde dich einfach.",
        "Jetzt brauche ich erst mal Kaffee, then we can talk.",
        "Happy birthday! Ich wünsche dir einen wunderschönen Tag.",
    ]
}

/// Hands out sentences in random order, each once before any comes back.
struct SentenceDeck {
    private var remaining: [TypingTexts: [String]] = [:]

    mutating func next(from texts: TypingTexts) -> String {
        if let fixed = LaunchOptions.typingTestSentence { return fixed }
        if remaining[texts, default: []].isEmpty { remaining[texts] = texts.sentences.shuffled() }
        return remaining[texts]!.removeLast()
    }

    /// More than anyone types in half a minute.
    mutating func many(from texts: TypingTexts, atLeast length: Int = 600) -> [String] {
        var sentences: [String] = []
        while sentences.reduce(0, { $0 + $1.count + 1 }) < length { sentences.append(next(from: texts)) }
        return sentences
    }
}
