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
        ("It is 2 m 5 cm wide.", "It is 5 cm wide.", "It is 2 m 5 cm wide."),
        ("Add 2 kg 300 grams of rice.", "Add 300 grams of rice.", "Add 2 kg 300 grams of rice."),
        // Neither "I'm" nor "in" is a unit.
        ("I'm sure it is 2 m 5 cm.", "I'm sure it is 5 cm.", "I'm sure it is 2 m 5 cm."),
        ("Cut 6 feet 2 inches in oak.", "Cut 6 feet in oak.", "Cut 6 feet 2 inches in oak."),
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
        // Corrected by the speaker.
        ("Set it for 1 hour 30 minutes. No, 30 minutes.", "Set it for 30 minutes."),
        ("Set it for 1 hour 30 minutes. No, thirty minutes.", "Set it for 30 minutes."),
        ("Add 2 kilos 300 grams. Actually, just 2 kilos.", "Add 2 kilos."),
        // No telling which one lost its weeks.
        ("One took 3 days, the other 2 weeks 3 days.", "One took 3 days, the other 3 days."),
        // Part of another number or unit.
        ("Wait 1 minute 5 seconds.", "Wait 65 seconds."),
        ("I was there 5 years 6 months.", "I was there 5.5 years."),
        ("Walk 1 km 5 m.", "Walk 1,005 m."),
        ("Move it 2 km 5 m.", "Move it 5 mm."),
        // Corrected in another spelling.
        ("Set it for 1 hour 30 minutes. No, 30 min.", "Set it for 30 minutes."),
    ])
    func otherMeasurementsAreLeftAlone(said: String, cleaned: String) {
        #expect(SpokenAmounts.restoringParts(from: said, in: cleaned) == cleaned)
    }

    /// Whatever the amounts are, an exact conversion to the smaller unit must come back unchanged.
    @Test(arguments: [("minute", "second", 60), ("hour", "minute", 60), ("day", "hour", 24), ("year", "month", 12), ("metre", "centimetre", 100)])
    func convertedAmountsAreLeftAlone(large: String, smaller: String, size: Int) {
        for first in 1...9 {
            for second in 1..<size {
                let said = "It was \(first) \(large)s \(second) \(smaller)s."
                let cleaned = "It was \(first * size + second) \(smaller)s."
                #expect(SpokenAmounts.restoringParts(from: said, in: cleaned) == cleaned)
            }
        }
    }

    /// However cleanup spells the units, nothing is missing when both amounts are there.
    @Test(arguments: [
        ("m meters metres", "cm centimeters centimetres"),
        ("kg kilos kilograms", "g grams"),
        ("hours hr hrs h", "minutes min mins m"),
        ("feet ft", "inches in"),
        ("pounds lb lbs", "ounces oz"),
        ("litres liters l", "millilitres milliliters ml"),
        ("gigabytes gigs GB", "megabytes megs MB"),
    ])
    func respelledUnitsAreLeftAlone(large: String, smaller: String) {
        var spellings: [(String, String)] = []
        for a in large.split(separator: " ") {
            for b in smaller.split(separator: " ") { spellings.append((String(a), String(b))) }
        }
        for (a, b) in spellings {
            for (c, d) in spellings {
                for cleaned in ["It is 2 \(c) 5 \(d).", "It is 2\(c) and 5\(d)."] {
                    #expect(SpokenAmounts.restoringParts(from: "It is 2 \(a) 5 \(b).", in: cleaned) == cleaned)
                }
            }
        }
    }
}
