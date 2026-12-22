import Foundation
import Testing
@testable import SayPillKit

@Suite struct LayoutTests {
    private func email(_ text: String, breaks: [Int]? = nil, _ place: Place = .email) async -> String { await TextLayout.format(text, for: place) { _ in breaks } }
    private func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    @Test func englishEmail() async {
        let out = await email("Hi Anna, thanks for the draft. I like the new structure. The second chapter is long. Could you cut it? On another topic, the office is closed on Friday. Please move your meetings. Best regards, Tom.", breaks: [2, 4])
        #expect(out == "Hi Anna,\n\nThanks for the draft. I like the new structure. The second chapter is long. Could you cut it?\n\nOn another topic, the office is closed on Friday. Please move your meetings.\n\nBest regards,\nTom")
    }
    @Test func germanEmail() async {
        #expect(await email("Sehr geehrte Frau Müller, vielen Dank für Ihre Nachricht. Der Termin passt. Mit freundlichen Grüßen, Tom Weber.")
                == "Sehr geehrte Frau Müller,\n\nvielen Dank für Ihre Nachricht. Der Termin passt.\n\nMit freundlichen Grüßen\nTom Weber")
        #expect(await email("Hallo Anna, bis morgen. Viele Grüße Tom") == "Hallo Anna,\n\nbis morgen.\n\nViele Grüße\nTom")
    }
    @Test func thanksIsOnlyASignOffWithAName() async {
        #expect(await email("Can you check? Thanks, Tom") == "Can you check?\n\nThanks,\nTom")
        for text in ["Thanks for your help.", "That works. Thanks for your help.", "This one is the best.", "He sends his best regards to Tom and the team."] { #expect(await email(text) == text) }
    }
    @Test func otherAppsStayUntouchedUnlessItIsClearlyAnEmail() async {
        #expect(await email("Hi Anna, are you coming?", .text) == "Hi Anna, are you coming?")
        #expect(await email("Hi Anna, it is done. Best regards, Tom", .text) == "Hi Anna,\n\nIt is done.\n\nBest regards,\nTom")
    }
    @Test func terminalsAndSingleLinesNeverGetABreak() async {
        let long = Array(repeating: "Hi Anna, this is a sentence.", count: 12).joined(separator: " ") + " New paragraph. Best regards, Tom"
        #expect(await email(long, breaks: [2, 5], .plain) == long)
        #expect(Place.classify(bundleID: "com.apple.Terminal", role: "AXTextArea", windowTitle: nil) == .plain)
        #expect(Place.classify(bundleID: "com.microsoft.VSCode", role: "AXTextArea", windowTitle: "Gmail") == .plain)
        #expect(Place.classify(bundleID: "com.apple.mail", role: "AXTextField", windowTitle: nil) == .plain)   // subject line
    }
    @Test func recognisesEmail() {
        #expect(Place.classify(bundleID: "com.apple.mail", role: "AXWebArea", windowTitle: nil) == .email)
        #expect(Place.classify(bundleID: "com.microsoft.Outlook", role: nil, windowTitle: nil) == .email)
        #expect(Place.classify(bundleID: "com.google.Chrome", role: "AXTextArea", windowTitle: "Inbox - a@b.c - Gmail - Google Chrome") == .email)
        #expect(Place.classify(bundleID: "com.google.Chrome", role: "AXTextArea", windowTitle: "Docs") == .text)
        #expect(Place.classify(bundleID: "com.apple.TextEdit", role: "AXTextArea", windowTitle: "Gmail notes") == .text)
    }
    @Test func spokenBreaks() async {
        #expect(await email("This is one. New paragraph. This is two.", .text) == "This is one.\n\nThis is two.")
        #expect(await email("Das ist eins. Neue Zeile. Das ist zwei.", .text) == "Das ist eins.\nDas ist zwei.")
        #expect(await email("Erster Teil. Neuer Absatz. Zweiter Teil.", .text) == "Erster Teil.\n\nZweiter Teil.")
        #expect(await email("We sell a new line of shoes.", .text) == "We sell a new line of shoes.")
        #expect(await email("Hi Anna, all good. New paragraph. See you. Best regards, Tom") == "Hi Anna,\n\nAll good.\n\nSee you.\n\nBest regards,\nTom")
    }
    @Test func longStretchesAreSplitWithAndWithoutTheModel() async {
        let text = "One is here. Two is here. Three is here. Four is here. Five is here. Six is here. Seven is here."
        #expect(await email(text, breaks: [4], .text) == "One is here. Two is here. Three is here. Four is here.\n\nFive is here. Six is here. Seven is here.")
        #expect(await email(text, .text) == "One is here. Two is here. Three is here. Four is here.\n\nFive is here. Six is here. Seven is here.")
        #expect(await email(text, breaks: [99, 0, -3, 1, 6], .text) == email(text, .text), "useless answers are ignored")
    }
    /// Chats and browsers: SayPill can't see that it is Gmail, so length decides.
    @Test func longTextIsReadableInEveryApp() async {
        let long = "The first page says thirty days and the second page says fourteen, which is a bit confusing for everybody here."
        #expect(await email([long, long, "Can you ask them?", "Thanks a lot.", "Bye."].joined(separator: " "), .text) == "\(long)\n\n\(long) Can you ask them? Thanks a lot. Bye.")
        #expect(await email("Hi Tom, \(long) \(long) \(long)", breaks: [1], .text) == "Hi Tom,\n\n\(long)\n\n\(long) \(long)")
        for short in ["Hi Anna, are you coming?", "Can you bring the charger? Mine is broken. Thanks.", long + " Okay."] { #expect(await email(short, .text) == short) }
        #expect(await email(String(repeating: "word ", count: 90) + "end.", .text) == String(repeating: "word ", count: 90) + "end.", "one long sentence stays whole")
    }
    @Test func newSubjectsStartAParagraph() async {
        let english = ["The rent is a bit high.", "It has a balcony.", "About the car, it is fixed.", "It cost a lot.", "Let me know what you think."]
        #expect(TextLayout.topicBreaks(english) == [2, 4])
        let german = ["Der Termin passt mir gut.", "Also, ich komme am Freitag.", "Zum Glück ist nichts passiert.", "Außerdem brauchen wir die Rechnung.", "Das Büro ist übrigens zu."]
        #expect(TextLayout.topicBreaks(german) == [3, 4])
    }
    @Test func wordsNeverChange() async {
        for text in ["Hi Anna, thanks a lot. It works! Does it? Yes, it does. Version 2.5 is out. See www.example.com for more. Also, call me. Cheers, Tom",
                     "Lieber Max, ich habe z. B. am 3. Mai Zeit. Passt das? Sag Bescheid. Außerdem fehlt noch etwas. Bitte schick es mir. Danke, Tom"] {
            for breaks in [nil, [1, 3], [2]] as [[Int]?] { #expect(await words(email(text, breaks: breaks)) == words(text)) }
        }
    }
    /// The real model in macOS. Skipped where it isn't available.
    @Test func appleModelAnswers() async {
        let s = ["I read the draft on the train.", "I like the new structure.", "The second chapter is too long.", "Could you cut it to two pages?", "On another topic, the office is closed on Friday.", "Please move your meetings to Thursday."]
        guard let breaks = await ParagraphFinder.find(s) else { return }
        #expect(!breaks.isEmpty && breaks.allSatisfy { (0..<s.count).contains($0) }, "\(breaks)")
    }
}
