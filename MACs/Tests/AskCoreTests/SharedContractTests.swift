import Foundation
import Testing
@testable import AskCore

private struct PromptContract: Decodable {
    let version: Int
    let cases: [Case]

    struct Case: Decodable {
        let file: String
        let expected: Expected?
    }

    struct Expected: Decodable {
        let title: String
        let question: String
        let body: String
        let options: [Option]
        let canCancel: Bool
        let hiddenLineCount: Int
        let isNumbered: Bool
        let multiSelect: MultiSelect?
        let form: Form?
    }

    struct MultiSelect: Decodable {
        let advanceLabel: String
        let cursorOnAdvance: Bool
    }

    struct Option: Decodable {
        let number: Int
        let label: String
        let isSelected: Bool
        let isTextInput: Bool
        let isChecked: Bool?
    }

    struct Form: Decodable {
        let total: Int
        let answeredCount: Int
        let isSubmitStage: Bool
        let label: String?
    }
}

@Suite("플랫폼 공통 프롬프트 계약")
struct SharedContractTests {
    @Test("같은 실물 화면은 공통 기대 결과로 해석한다", arguments: ["❯", ">"])
    func sharedFixtures(cursor: String) throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let contract = try JSONDecoder().decode(PromptContract.self,
            from: Data(contentsOf: root.appendingPathComponent("tests/contracts/prompt-contract.json")))
        #expect(contract.version == 1)
        for item in contract.cases {
            let screen = try String(contentsOf: root.appendingPathComponent(
                "MACs/Tests/AskCoreTests/Fixtures/\(item.file)"), encoding: .utf8)
            let result = PromptParse.parse(screen: screen.replacingOccurrences(of: "❯", with: cursor))
            guard let expected = item.expected else {
                #expect(result == nil, "\(item.file)")
                continue
            }
            let actual = try #require(result, "\(item.file)")
            #expect(actual.title == expected.title)
            #expect(actual.question == expected.question)
            #expect(actual.body == expected.body)
            #expect(actual.canCancel == expected.canCancel)
            #expect(actual.hiddenLineCount == expected.hiddenLineCount)
            #expect(actual.isNumbered == expected.isNumbered)
            #expect(actual.options.map(\.number) == expected.options.map(\.number))
            #expect(actual.options.map(\.label) == expected.options.map(\.label))
            #expect(actual.options.map(\.isSelected) == expected.options.map(\.isSelected))
            #expect(actual.options.map(\.isTextInput) == expected.options.map(\.isTextInput))
            #expect(actual.options.map(\.isChecked) == expected.options.map(\.isChecked), "\(item.file)")
            #expect(actual.multiSelect?.advanceLabel == expected.multiSelect?.advanceLabel, "\(item.file)")
            #expect(actual.multiSelect?.cursorOnAdvance == expected.multiSelect?.cursorOnAdvance, "\(item.file)")
            #expect(actual.form?.total == expected.form?.total)
            #expect(actual.form?.answeredCount == expected.form?.answeredCount)
            #expect(actual.form?.isSubmitStage == expected.form?.isSubmitStage)
            #expect(actual.form?.label == expected.form?.label)
        }
    }
    @Test("ASCII 입력창과 인용문은 선택지가 아니다")
    func asciiFalsePositives() {
        let screens = [
            "Question\n > typed input\n   continued input",
            "Question\n > only one line\n\n Esc to cancel",
            "Question\n > first line\n    wrong indentation\n\n Esc to cancel",
            "Question\n > quoted option\n   sibling option\n\n Esc to cancel\n > current input",
            "Question\n > 1. First\n   2. Second",
        ]
        for screen in screens {
            #expect(PromptParse.parse(screen: screen) == nil)
        }
    }

}
