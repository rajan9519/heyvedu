import Testing
@testable import HeyVedu

struct NameGuardTests {
    private func check(_ said: String, _ cleaned: String, _ expected: String, vocabulary: [String] = []) {
        let swaps = NameGuard.swaps(from: said, in: cleaned, vocabulary: vocabulary)
        #expect(NameGuard.undoing(swaps, in: cleaned) == expected)
    }

    private func unchanged(_ said: String, _ cleaned: String, vocabulary: [String] = []) {
        check(said, cleaned, cleaned, vocabulary: vocabulary)
    }

    @Test func aDifferentNameIsPutBack() {
        check("Deploy it to Warsal once Rajan approves.", "Deploy it to AWS once Rajan approves.",
              "Deploy it to Warsal once Rajan approves.")
        check("Um, move it to Versal, and stop the old one.", "Move it to Azure, and stop the old one.",
              "Move it to Versal, and stop the old one.")
    }

    @Test func punctuationAndLayoutStay() {
        check("Hi Olga send it to Hearsal. Thanks Rajan", "Hi Olga,\n\nSend it to (Heroku).\n\nThanks,\nRajan",
              "Hi Olga,\n\nSend it to (Hearsal).\n\nThanks,\nRajan")
    }

    @Test func repairedSpellingsStay() {
        unchanged("Push it to Netlefy tonight.", "Push it to Netlify tonight.")
        unchanged("The bug is in Jeera already.", "The bug is in Jira already.")
        unchanged("Set it up in Cooper Nettles.", "Set it up in Kubernetes.")
    }

    @Test func dictionaryTermsStay() {
        unchanged("Ask Shivon about it.", "Ask Siobhan about it.", vocabulary: ["Siobhan"])
        unchanged("Ask Chavorn about it.", "Ask Siobhan about it.", vocabulary: ["Siobhan"])
        check("Ask Chavorn about it.", "Ask Siobhan about it.", "Ask Chavorn about it.")
    }

    @Test func possessivesAreTheSameName() {
        unchanged("Borrow Chavorn's pen.", "Borrow Siobhan's pen.", vocabulary: ["Siobhan"])
        check("Borrow Chavorn's pen.", "Borrow Siobhan’s pen.", "Borrow Chavorn’s pen.")
    }

    @Test func aRepeatedNameIsPutBack() {
        check("He said Tuesday but I think he meant Thursday.", "He said Thursday, but I think he meant Thursday.",
              "He said Tuesday, but I think he meant Thursday.")
    }

    @Test func correctionsStay() {
        unchanged("Book it for Monday, no wait, Tuesday.", "Book it for Tuesday.")
        unchanged("Lunch on Monday at one, sorry, on Friday at one.", "Lunch on Friday at 1.")
        unchanged("Send it to John, sorry, I mean Jane.", "Send it to Jane.")
        unchanged("Meet at John's place at six. Sorry, I mean Jane.", "Meet at Jane's place at 6.")
    }

    @Test func ordinaryEditsStay() {
        unchanged("We saw Doctor Patel and Mister Rao.", "We saw Dr. Patel and Mr. Rao.")
        unchanged("he is gonna call mister rao", "He is going to call Mr. Rao.")
        unchanged("Meet on March Third at the office.", "Meet on March 3 at the office.")
        unchanged("Okay so I Think it works.", "I think it works.")
        unchanged("", "")
        unchanged("Um.", "")
    }
}
