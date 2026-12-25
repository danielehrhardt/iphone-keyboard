extension Typist {

    /// What an error costs and what a word is worth, in nats, so that a cost is −ln of how often
    /// something happens. The values come from tuning against simulated typing, see
    /// `TypingBenchmark`.
    public struct Parameters: Sendable {

        // MARK: Touches

        /// Scatter of a touch around the key centre, in key pitches.
        public var sigmaX: Float = 0.3
        public var sigmaY: Float = 0.26
        /// The finger went for the key next to the right one: scatter alone would hardly ever get
        /// to its middle.
        public var neighbourKey: Float = 7
        /// A double tap misses both times the same way (hakko → hallo): the second miss is nearly free.
        public var repeatedMiss: Float = 1
        /// A letter nowhere near the finger: the typist meant to type it (seperat → separat).
        public var wrongLetter: Float = 12
        /// ü on a layout where it shares the u key.
        public var foldedUmlaut: Float = 0.7
        /// u for ü although there is a key for it (fur → für).
        public var umlautForBase: Float = 4.25
        /// ue for ü (fuer → für).
        public var digraph: Float = 1

        // MARK: Errors

        public var skippedLetter: Float = 4.25
        /// One of two equal letters is missing (komen → kommen).
        public var skippedDouble: Float = 3.5
        public var extraLetter: Float = 9
        /// An extra letter right where the previous tap was.
        public var doubledLetter: Float = 5.75
        public var swappedLetters: Float = 4
        public var missedSpace: Float = 6.75
        /// On top of that when the model has never seen the two words together: then they are more
        /// likely one word it doesn't know (gegengezeichnet), or a small letter where the second
        /// word has a capital.
        public var unseenPair: Float = 5
        public var smallSecond: Float = 1.5
        /// The same where the second word was typed with a capital (dieBetten), and what it costs to
        /// read such a capital as part of one word all the same.
        public var capitalSpace: Float = 0.5
        public var innerCapital: Float = 3
        /// Two parts make a new compound (Weihnachtsmarkt + Stand).
        public var compoundJoint: Float = 4

        // MARK: Spelling differences the letters don't show

        /// ss for ß.
        public var sharpS: Float = 0.3
        /// s for ß.
        public var plainS: Float = 3
        /// A missing accent or apostrophe (dont → don't).
        public var accent: Float = 2
        public var casing: Float = 0.5
        /// A capital was typed in mid-sentence, but the word has none.
        public var needlessCapital: Float = 6

        // MARK: Words

        public var languageModelWeight: Float = 1
        /// Going on beyond what was typed, and for every letter of it.
        public var completion: Float = 1
        public var completionPerLetter: Float = 0.1
        /// A word no dictionary has: on top of the model's share for unknown words, and how much
        /// the character model counts.
        public var unknownWord: Float = 0
        public var characterModelWeight: Float = 0.86
        /// A word of random letters (lol, xq): the character model never makes a word unlikelier
        /// than this much on top of throwing a die for every letter.
        public var randomLetters: Float = 3
        /// What a capital in mid-sentence speaks for an unknown word: it is a name.
        public var unknownCapitalized: Float = -0.75

        // MARK: Replacing the literal: how much better the candidate has to be

        /// Instead of a word no dictionary has.
        public var unknownMargin: Float = 1.5
        /// The same letters in the casing or spelling the dictionary has (haus, weiss).
        public var variantMargin: Float = 0.5
        /// Instead of a real word.
        public var knownMargin: Float = 1
        /// The other casing or spelling of a real word (das essen → das Essen).
        public var knownVariantMargin: Float = 2.5
        /// The same where the word belongs to another language than the text and this one writes it
        /// with a capital (der account → der Account), and how far that language has to lead.
        public var borrowedMargin: Float = 0
        public var borrowedLead: Float = 1

        /// A longer word this much more likely than the best correction means that the typist
        /// stopped in the middle of it: nothing is corrected then (mor, not mir, on the way to
        /// morgen). It takes more where the letters so far have a slip in them (wahrscj).
        public var completionVeto: Float = 3
        public var slippedCompletionVeto: Float = 6
        /// Finishing a word no dictionary has: from how many letters on, how much better the whole
        /// word has to be, and how likely any other ending may be next to it.
        public var unfinishedLetters = 5, unfinishedName = 7
        public var unfinishedMargin: Float = 3
        public var unfinishedDoubt: Float = 0.15
        /// What a suggestion next to a finished word needs, as a share of the odds.
        public var leastContraction: Float = 0.005, leastContinuation: Float = 0.0003, leastOther: Float = 0.002
        /// Instead of two words, with a letter for the space between them (blu iger).
        public var joinMargin: Float = 1
        /// Up to this distance (as a cost) from the letters above it a hit on the space bar may
        /// have been meant for one of them, and so may one on shift.
        public var spaceReach: Float = 5.5

        /// A letter hit shift, or the space bar right after a space: how rare that is next to
        /// pressing the key on purpose. Shift was pressed on purpose all the more before a word
        /// that has a capital anyway (Till, still).
        public var letterOnShift: Float = 2
        public var letterAfterSpace: Float = 2
        public var properCapital: Float = 3

        // MARK: Languages

        /// How much one word can move the balance, how much of the old balance stays, and how far
        /// it can tip.
        public var languageStep: Float = 2
        /// How far the first language leads until something has been typed.
        public var otherLanguagesAtFirst: Float = 1.5
        public var languageDecay: Float = 0.75
        public var languageBound: Float = 4

        // MARK: Beam

        public var beamWidth = 64
        /// Hypotheses this far behind the best are dropped.
        public var beamDepth: Float = 15

        public init() {}
    }
}
