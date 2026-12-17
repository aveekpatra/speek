import Testing
@testable import Speek

struct TextCleanupTests {
    @Test func removesFillerSounds() {
        #expect(TextCleanup.clean("Um, so I think, uh, we should go.") == "So I think, we should go.")
        #expect(TextCleanup.clean("hmm let me check") == "Let me check")
    }

    @Test func collapsesStutters() {
        #expect(TextCleanup.clean("I I think the the plan works") == "I think the plan works")
        #expect(TextCleanup.clean("we should, we should meet") == "We should meet")
    }

    @Test func keepsIntentionalRepeats() {
        #expect(TextCleanup.clean("I knew that that was wrong") == "I knew that that was wrong")
        #expect(TextCleanup.clean("it was very very good") == "It was very very good")
    }

    @Test func keepsLinksAndNumbers() {
        #expect(TextCleanup.clean("open example.com and pay 3.50") == "Open example.com and pay 3.50")
    }

    @Test func onlyFillersBecomesEmpty() {
        #expect(TextCleanup.clean("Um. Uh.").isEmpty)
    }
}

struct VocabularyTests {
    @Test func replacesWholeWordsOnce() {
        let entries = [VocabularyEntry(term: "Aveek", heardAs: "a week"), VocabularyEntry(term: "Lexyos", heardAs: "lexus")]
        #expect(Vocabulary.apply("Tell a week about Lexus", entries: entries) == "Tell Aveek about Lexyos")
        #expect(Vocabulary.apply("weekly lexusx", entries: entries) == "weekly lexusx")
    }

    @Test func hintsWithoutHeardAsChangeNothing() {
        #expect(Vocabulary.apply("hello", entries: [VocabularyEntry(term: "Hello", heardAs: "")]) == "hello")
    }
}

struct RefinerGuardTests {
    @Test func acceptsCleanedVersion() {
        #expect(Refiner.isFaithful("I think we should meet on Wednesday at 3 PM.",
                                   to: "So I think we should we should meet on Tuesday no wait Wednesday at like three pm"))
    }

    @Test func rejectsAnswers() {
        #expect(!Refiner.isFaithful("Sure! The capital of France is Paris.", to: "what is the capital of France question mark"))
    }

    @Test func rejectsInventedText() {
        #expect(!Refiner.isFaithful("Dear team, I hope this message finds you well. Please find attached the quarterly report and summary.",
                                    to: "send the report"))
    }

    @Test func shortDictationsSkipTheModel() {
        #expect(!Refiner.needsModel("Sounds good"))
        #expect(Refiner.needsModel("Tuesday, no wait, Wednesday"))
    }

    @Test func splitsLongTextBySentence() {
        let text = String(repeating: "This is one sentence. ", count: 200)
        let chunks = Refiner.chunks(of: text, limit: 400)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= 420 })
    }
}

struct TermExtractorTests {
    @MainActor @Test func findsNamesAndIdentifiers() {
        let terms = TermExtractor.terms(fromLines: ["Meeting with Aveek about FluidAudio and GPT4", "File Edit View"], limit: 10)
        #expect(terms.contains("FluidAudio"))
        #expect(terms.contains("GPT4"))
        #expect(!terms.contains("File"))
    }
}

struct TermSnapperTests {
    @MainActor @Test func snapsSoundAlikeNames() {
        let terms = ["Aveek", "Lexyos", "FluidAudio"]
        #expect(TermSnapper.snap("Send it to Avik today", terms: terms) == "Send it to Aveek today")
        #expect(TermSnapper.snap("I pushed it to Lexias and fluid audio", terms: terms) == "I pushed it to Lexyos and FluidAudio")
    }

    @MainActor @Test func leavesOrdinaryWordsAlone() {
        #expect(TermSnapper.snap("See you in a week, avid reader", terms: ["Aveek", "David"]) == "See you in a week, avid reader")
    }
}

struct VoiceLevelTests {
    @Test func silenceReadsFlatAndSpeechShows() {
        var floor: Float = -50
        // Room noise settles the floor; it reads as nothing.
        for _ in 0..<20 { _ = Recorder.voiceLevel(average: -52, peak: -48, floor: &floor) }
        #expect(Recorder.voiceLevel(average: -52, peak: -48, floor: &floor) < 0.05)
        // Quiet speech, about 10 dB over the room, still shows.
        let quiet = Recorder.voiceLevel(average: -44, peak: -38, floor: &floor)
        #expect(quiet > 0.2 && quiet < 0.6)
        // Close, loud speech fills it.
        #expect(Recorder.voiceLevel(average: -18, peak: -8, floor: &floor) == 1)
    }

    @Test func floorRisesSlowly() {
        var floor: Float = -60
        for _ in 0..<20 { _ = Recorder.voiceLevel(average: -30, peak: -25, floor: &floor) }
        #expect(floor > -60 && floor <= -58.9) // one second of speech moves it 1 dB
    }
}

struct PillScaleTests {
    @Test func roomIsFlatAndWordsRiseAndFall() {
        var peak = LiveBarsView.minimumPeak
        #expect(LiveBarsView.scaled(above: 2, peak: &peak) == 0)
        // A loud syllable reaches the top; the quieter parts of words stay well below it.
        #expect(LiveBarsView.scaled(above: 36, peak: &peak) == 1)
        let softer = LiveBarsView.scaled(above: 24, peak: &peak)
        #expect(softer > 0.3 && softer < 0.75)
        #expect(LiveBarsView.scaled(above: 12, peak: &peak) < 0.15)
    }

    @Test func quietVoicesStillShow() {
        var peak = LiveBarsView.minimumPeak
        // Someone speaking softly, 14 dB over the room: visible, not pinned to the top.
        let soft = LiveBarsView.scaled(above: 14, peak: &peak)
        #expect(soft > 0.2 && soft < 0.8)
    }
}

struct RefineLevelTests {
    @Test func levelsDecideWhenTheModelRuns() {
        #expect(!Refiner.needsModel("we should meet on Wednesday at three to go over it", level: .clean))
        #expect(!Refiner.needsModel("I has a question", level: .refined))
        #expect(Refiner.needsModel("I has a question", level: .polished))
        #expect(!Refiner.needsModel("Sounds good", level: .polished))
    }

    @Test func polishedMayFixGrammarButNotRewrite() {
        let input = "she dont know if they was coming to the party so we has to wait until they tells us"
        let fixed = "She doesn't know if they were coming to the party, so we have to wait until they tell us."
        #expect(Refiner.isFaithful(fixed, to: input, level: .polished))
        #expect(!Refiner.isFaithful("She is unsure whether they will attend, so we will wait.", to: input, level: .polished))
        // A swapped name is never accepted.
        #expect(!Refiner.isFaithful("I pushed the fix to Aveek yesterday.", to: "I pushed the fix to Lexyos and FluidAudio yesterday.", level: .polished))
    }

    @Test func promptTextNeverLeaks() {
        #expect(!Refiner.isFaithful("start in lowercase. Goes to the gym after work if it doesn't rain.",
                                    to: "Goes to the gym after work if it don't rain.", level: .refined))
    }

    @Test func repeatedTextBeforeTheCursorIsDropped() {
        #expect(Refiner.removingRepeat(of: "Yesterday I met Sarah at the office,",
                                       from: "Yesterday I met Sarah at the office, and then we were going to grab dinner.")
                == "and then we were going to grab dinner.")
        #expect(Refiner.removingRepeat(of: "I think", from: "go to the gym.") == "go to the gym.")
    }
}

struct NegationTests {
    @Test func misheardNegationsComeBack() {
        #expect(TextCleanup.fixNegations("we should move the launch because the design ice ready") == "we should move the launch because the design isn't ready")
        #expect(TextCleanup.fixNegations("I cant make it because my car ice working again") == "I can't make it because my car isn't working again")
        #expect(TextCleanup.fixNegations("yeah it ice ready yet maybe friday") == "yeah it isn't ready yet maybe friday")
        #expect(TextCleanup.fixNegations("please doe merge that branch yet") == "please don't merge that branch yet")
        #expect(TextCleanup.fixNegations("Dont worry, it isnt late") == "Don't worry, it isn't late")
    }

    @Test func realIceAndDoeStay() {
        for text in ["I would like some ice cream", "the water is ice cold", "we need more ice for the party",
                     "a doe ran across the road", "the lake ice melted overnight", "put the ice in the cooler"] {
            #expect(TextCleanup.fixNegations(text) == text)
        }
    }

    @Test func correctSentencesStayPositive() {
        for text in ["the design is ready so we can launch", "I can make it tonight", "all the tests are passing"] {
            #expect(TextCleanup.fixNegations(text) == text)
        }
    }
}
