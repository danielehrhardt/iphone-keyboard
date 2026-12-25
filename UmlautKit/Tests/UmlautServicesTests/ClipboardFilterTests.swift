import XCTest
@testable import UmlautServices

final class ClipboardFilterTests: XCTestCase {

    func testSecrets() {
        for text in [
            // Codes
            "123456", "12345678", " 482913\n", "123-456", "123 456", "G-482913",
            // Passwords
            "Tr0ub4dor&3", "xK7zQpLmN", "f3Kd9Qz1", "hukboz-7pibHy-cyqmos", "k9#mP2$vL5", "P@ssw0rd!", "P@ssword", "#aB3$kL9x", "\"xK7zQpLmN\"",
            "Xy7-Kq2-Zp9L", "W269N-WFGWX-YVC9B-4J6C9-T83GX", "d41d8cd98f00b204e9800998ecf8427e", "dGhpcyBpcyBhIHNlY3JldCB0b2tlbg==",
            // Keys, also within other text
            "sk-ant-api03-0123456789abcdefghij", "sk-proj-abcdefghijklmnopqrstuvwx", "sk_live_" + "abcdefghijklmnopqrstuvwx", "AIzaSyA0123456789abcdefghijklmnop",
            "ghp_abcdefghijklmnopqrstuvwxyzABCDEFGHIJ", "github_pat_11ABCDEFG0abcdefghijkl_mnop", "glpat-abcdefghijklmnopqrst", "xoxb-123456789012-abcdefghijkl",
            "AKIAIOSFODNN7EXAMPLE", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abcdefghijklmnop",
            "export OPENAI_API_KEY=sk-proj-abcdefghijklmnopqrstuvwx", "Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abcdefghijklmnop",
            "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEA\n-----END OPENSSH PRIVATE KEY-----",
            "otpauth://totp/Umlaut:max?secret=JBSWY3DPEHPK3PXP", "postgres://max:geheim@db.example.com/app",
        ] { XCTAssertTrue(ClipboardFilter.looksLikeSecret(text), text) }
    }

    /// Enough to delete what is stored already.
    func testKeysAreCertain() {
        for text in ["sk-ant-api03-0123456789abcdefghij", "TOKEN=ghp_abcdefghijklmnopqrstuvwxyzABCDEFGHIJ", "otpauth://totp/Umlaut:max?secret=JBSWY3DPEHPK3PXP"] {
            XCTAssertTrue(ClipboardFilter.containsKey(text), text)
        }
        for text in ["xK7zQpLmN", "482913", "sommer2024", "iPhone15"] { XCTAssertFalse(ClipboardFilter.containsKey(text), text) }
    }

    func testWhatIsKept() {
        for text in [
            // Links and addresses
            "https://www.example.com/artikel/2024/Ab3dEf9", "http://example.com:8080/?q=1", "www.dhl.de/sendung?id=123", "github.com/foo/Bar123", "example.de",
            "maps.app.goo.gl/AbC123xYz", "mailto:max@example.com", "max.mustermann1980@example.com", "Rechnung2024.pdf",
            // Phone numbers, IBANs
            "+491701234567", "+49 170 1234567", "01701234567", "0170-1234567", "030/1234567", "(030)1234567", "DE89370400440532013000", "DE89 3704 0044 0532 0130 00",
            "GB82WEST12345698765432",
            // Numbers
            "JJD000390007812345678", "RR123456785DE", "1Z999AA10123456784", "302-1234567-1234567", "RE-2024-00123", "00340434161094042557",
            "Deine Sendung JJD000390007812345678 kommt morgen", "Bestellung AB12-CD34 ist da", "Dein Code ist 482913", "24.12.2026", "1.234,56", "12:30", "42",
            // Names of people, files, things
            "@max_mustermann", "@max_muster99", "#Weihnachten", "#wm2026", "/Users/max/file1.txt", "~/Fotos/IMG_1234", "C:\\Users\\Max\\Brief2.docx",
            "src/App2/Main.swift", "video.mp4", "IMG_1234.JPG", "aK3dQ9xZ.pdf", "M-AB1234", "B-MW1234E", "DEUTDEFF500", "GENODEF1M04", "80331", "1010", "007",
            "iPhone15", "iPhone15ProMax", "Windows11", "MP3-Player", "WH-1000XM5", "RTX4090Ti", "HTML5Player", "10x20x30cm", "X7K9QP", "4e42ece",
            // Like a password, but like a product, too
            "sommer2024", "hunter2", "Hund123!", "geheim-1234", "Müller1980",
            // Words
            "Hallo", "Hallo!!!", "Waaaas???", "Donaudampfschifffahrtsgesellschaft", "KeyboardViewController", "LEBENSVERSICHERUNG", "E-Mail-Adresse",
            "und/oder", "AT&T", "R&D-Team", "FRITZ!Box", "Kund*innen", "McDonald’s", "Formel-1-Weltmeister", "3-Zimmer-Wohnung", "24-Stunden-Dienst", "Covid-19",
            "H2O", "MP3", "geht’s?", "„Moin“", "🎄🎄🎄", "Straße", "€100", #"{"a":1,"b":2,"cd":3}"#,
            "Привет2024мир", "今天是2024年12月24日晚上见", "Wir treffen uns um 8 am Hbf.\nBring P@sta mit!", "",
        ] { XCTAssertFalse(ClipboardFilter.looksLikeSecret(text), text) }
    }

    func testMarkedClips() {
        for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"] {
            XCTAssertTrue(ClipboardFilter.isConcealed(["public.utf8-plain-text", type]), type)
        }
        XCTAssertFalse(ClipboardFilter.isConcealed(["public.utf8-plain-text", "public.html", "org.nspasteboard.source"]))
    }
}
