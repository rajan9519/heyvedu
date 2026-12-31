import Testing
@testable import HeyVedu

struct SpokenAmountsTests {
    @Test(arguments: [
        ("Set it to 3 billion 300 million bytes.", "Set it to 3.3 billion bytes."),
        ("It's worth $2 trillion $900 billion.", "It's worth $2.9 trillion."),
        ("Profit was 2 million 50 thousand rupees.", "Profit was 2.05 million rupees."),
        ("nine billion forty million dollars", "9.04 billion dollars"),
        ("two million and fifty thousand of them", "2.05 million of them"),
        ("six billion two hundred and fifty million", "6.25 billion"),
        ("a million two hundred thousand three hundred", "1,200,300"),
        ("three hundred thousand two hundred.", "300,200."),
        ("forty-five thousand six hundred and seventy eight", "45,678"),
        ("one trillion one billion", "1.001 trillion"),
        ("one trillion one million", "1,000,001,000,000"),
    ])
    func amountsAreJoined(said: String, expected: String) {
        #expect(SpokenAmounts.joined(said) == expected)
    }

    @Test(arguments: [
        "", "We need five million of them.", "It was two thousand eleven.", "In two thousand four hundred BC.",
        "We need 3 billion, sorry, 300 million bytes.", "We sold 3 million, 300 thousand more than last year.",
        "Between two million and three hundred thousand people.", "From 2 million 3 million came back.",
        "It rose from five million to six million.", "two point three billion four hundred million",
        "a million and a half", "one million two hundred thousand and fifty", "Of the two million twenty left.",
        "They raised two million and two people left.", "Between 2 million and 3 million.", "2.5 million 300 thousand",
        "Hundreds of thousands, a million.", "twenty twenty four", "Call 98450 12345.", "$3 million £200 thousand",
        "a thousand and one nights", "one hundred thousand and fifty",
    ])
    func ambiguousAmountsAreLeftAlone(said: String) {
        #expect(SpokenAmounts.joined(said) == said)
    }

    @Test(arguments: [
        ("Order 2 weeks 3 days please.", "Order 3 days, please.", "Order 2 weeks 3 days, please."),
        ("Add 2 kilos 300 grams of rice.", "Add 300 grams of rice.", "Add 2 kilos 300 grams of rice."),
        ("It came to 2 gigabytes 500 megabytes.", "It came to 2 gigabytes.", "It came to 2 gigabytes 500 megabytes."),
    ])
    func missingPartsAreRestored(said: String, cleaned: String, expected: String) {
        #expect(SpokenAmounts.restoringParts(from: said, in: cleaned) == expected)
    }

    @Test(arguments: [
        ("Make it 2 hours, no, 20 minutes.", "Make it 20 minutes."),
        ("It takes 3 days 4 days.", "It takes 4 days."),
        ("Bake 1 hour 15 minutes.", "Bake for one hour and 15 minutes."),
        ("It weighs 7 pounds 6 ounces.", "It weighs 7 pounds, 6 ounces."),
        ("Room 4 people 5 chairs.", "Room 5 chairs."),
    ])
    func otherMeasurementsAreLeftAlone(said: String, cleaned: String) {
        #expect(SpokenAmounts.restoringParts(from: said, in: cleaned) == cleaned)
    }
}
