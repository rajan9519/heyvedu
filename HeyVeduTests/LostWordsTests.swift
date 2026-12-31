import Testing
@testable import HeyVedu

struct LostWordsTests {
    @Test(arguments: [
        ("It costs 499 rupees a month. Not 599.", "It costs 499 rupees a month, not 599."),
        ("It leaves at six fifteen. Not six fifty. Tell Ana.", "It leaves at six fifteen, not six fifty. Tell Ana."),
        ("Send it to Lagos. Not Leeds.", "Send it to Lagos, not Leeds."),
        ("Room three or five is booked, so please use room four twelve.", "Room 3 or 5 is booked, so please use room 412."),
        ("Gate 3 or 5 is shut, use gate six oh two.", "Gate 3 or 5 is shut, use gate 602."),
        ("Bus nine or six is late, take bus three twenty one.", "Bus 9 or 6 is late, take bus 321."),
        // A time isn't a room: only the same word's numbers are written out.
        ("Room two or six is free at four twelve.", "Room 2 or 6 is free at four twelve."),
    ])
    func riskyWordingIsChanged(said: String, expected: String) {
        #expect(LostWords.reworded(said) == expected)
    }

    @Test(arguments: [
        "I need 3 tickets. Not 3, 4.", "I need 3 tickets. Not 3. 4.", "It costs 499. Not 499.",
        "Send it to Priya. Not Priya. Rahul.", "Meet at five. Not six. No, seven.",
        "The report is finished. Not bad for a monday.", "Is it done? Not yet.", "Not 599.",
        "Bring three or five, no wait, six chairs.", "Two or three hundred people came.",
        "Twenty five or thirty of them.", "It takes two or three and a half days.", "Tea or coffee.", "",
    ])
    func otherWordingIsLeftAlone(said: String) {
        #expect(LostWords.reworded(said) == nil)
        #expect(!LostWords.isMissing(from: "", said: said))
    }

    @Test(arguments: [
        ("It costs 499 a month. Not 599.", "It costs 499 a month."),
        ("Room three or five is booked, so use room four twelve.", "Room 412 is booked, so use room 412."),
        ("Bus four or two is full, so take bus three eleven.", "Bus 4 or 2 is full, so take bus 312."),
        ("Page four or five has the chart.", "Page 405 has the chart."),
    ])
    func lossIsNoticed(said: String, cleaned: String) {
        #expect(LostWords.isMissing(from: cleaned, said: said))
    }

    @Test(arguments: [
        ("It costs 499 a month. Not 599.", "It costs $499 a month, not $599."),
        ("We don't need 12. Not 20.", "We don’t need 12, not 20."),
        ("Room three or five is booked, so use room four twelve.", "Room three or 5 is booked, so use room 412."),
        ("It went up by three or five percent.", "It went up by 3 or 5%."),
        ("Pay three or five dollars.", "Pay $3 or $5."),
    ])
    func nothingMissing(said: String, cleaned: String) {
        #expect(!LostWords.isMissing(from: cleaned, said: said))
    }

    @Test func onlyTheSentenceWithTheChoiceIsKept() {
        let pieces = LostWords.keepingChoices("Um, hi Ana. Lift 3 or 2 is out, take lift 640. It opens at 9. So, thanks.")
        #expect(pieces?.map(\.text) == ["Um, hi Ana.", "Lift 3 or 2 is out, take lift 640.", "It opens at 9. So, thanks."])
        #expect(pieces?.map(\.isKept) == [false, true, false])
        #expect(LostWords.keepingChoices("It costs 499, not 599.") == nil)
    }
}
