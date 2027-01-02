import Testing
@testable import HeyVedu

struct EditWatcherTests {
    @Test func splitsAtTheCaret() {
        let split = EditWatcher.split("Hi team. Ship it today. Thanks", inserted: "Ship it today.", caret: 23)
        #expect(split?.before == "Hi team. ")
        #expect(split?.after == " Thanks")
    }

    @Test func fallsBackToTheLastOccurrence() {
        let split = EditWatcher.split("ok ok", inserted: "ok", caret: nil)
        #expect(split?.before == "ok ")
        #expect(split?.after == "")
        #expect(EditWatcher.split("hello", inserted: "bye", caret: 5) == nil)
    }

    @Test func readsTheEditBetweenUnchangedText() {
        #expect(EditWatcher.editedSpan(in: "Hi team. Ship it tomorrow. Thanks", before: "Hi team. ", after: " Thanks") == "Ship it tomorrow.")
        #expect(EditWatcher.editedSpan(in: "Hello team. Ship it. Thanks", before: "Hi team. ", after: " Thanks") == nil)
    }

    @Test func emptiedFieldIsNotAnEdit() {
        #expect(EditWatcher.editedSpan(in: "", before: "", after: "") == nil)
        #expect(EditWatcher.editedSpan(in: "Hi  Thanks", before: "Hi ", after: " Thanks") == nil)
        // Claude's editor after sending a message.
        #expect(EditWatcher.editedSpan(in: "\n", before: "", after: "") == nil)
    }

    private func check(_ span: String, of inserted: String, _ expected: String?) {
        #expect(EditWatcher.editedDictation(in: span, inserted: inserted) == expected)
    }

    @Test func editsOfTheDictationAreKept() {
        check("Ship it tomorrow.", of: "Ship it today.", "Ship it tomorrow.")
        check("Please send Priya the final report!", of: "Send Priya the report.", "send Priya the final report!")
        check("We ship on Friday.", of: "We can ship it on Friday.", "We ship on Friday.")
        check("明日会議があります。", of: "今日会議があります。", "明日会議があります。")
    }

    @Test func textTypedAroundTheDictationIsLeftOut() {
        check("Ship it today. My password is 1234.", of: "Ship it today.", "Ship it today.")
        check("Ship it today.hunter2", of: "Ship it today.", "Ship it today.")
        check("Ship it today, or it waits until after today.", of: "Ship it today.", "Ship it today.")
        check("Ship it tomorrow. My password is 1234.", of: "Ship it today.", "Ship it tomorrow.")
        check("My pin is 1234. Ship it now today.", of: "Ship it today.", "Ship it now today.")
        check("Ship it today." + String(repeating: " More text here.", count: 2_000), of: "Ship it today.", "Ship it today.")
    }

    @Test func otherTextIsNotAnEdit() {
        check("Message #general", of: "On my way.", nil)
        check("Lunch?", of: "On my way.", nil)
        check("No.", of: "Yes.", nil)
        check("Call me. My pin is 1234 and I will explain later.", of: "Call me later.", nil)
        check("...", of: "Yes.", nil)
        check("Yes.", of: "...", nil)
        // An older copy was found before the paste landed.
        check("Yes.Yes.", of: "Yes.", "Yes.")
    }

    @Test func whitespaceOnlyChangesAreNotEdits() {
        #expect(!EditWatcher.isEdit("Ship it. ", of: "Ship it."))
        #expect(EditWatcher.isEdit("Ship it now.", of: "Ship it."))
    }
}
