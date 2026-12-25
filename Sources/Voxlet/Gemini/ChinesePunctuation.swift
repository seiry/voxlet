import Foundation

/// gemini-transcribe-live-1 writes "好的, 我知道了" with ASCII punctuation, whatever the language codes say.
enum ChinesePunctuation {
    private static let fullWidth: [Character: Character] = [",": "，", ".": "。", "?": "？", "!": "！", ";": "；", ":": "："]
    private static let clauseEnds = Set("，。？！；：、\n")

    static func normalize(_ text: String) -> String {
        let isChinese = text.contains(where: isHan) && !text.contains(where: isKanaOrHangul)
        guard isChinese else { return text }

        let characters = Array(text)
        var result = ""
        var clauseHasHan = false
        var index = 0
        while index < characters.count {
            let character = characters[index]
            let next = characters[(index + 1)...].firstIndex { $0 != " " } ?? characters.count
            let endsClause = next > index + 1 || next == characters.count || isHan(characters[next])
            let nextIsHan = next < characters.count && isHan(characters[next])
            if let replacement = fullWidth[character], endsClause {
                if clauseHasHan || nextIsHan {
                    result.append(replacement)
                    index = next
                } else {
                    result.append(character)
                    index += 1
                }
                clauseHasHan = false
                continue
            }
            clauseHasHan = !clauseEnds.contains(character) && (clauseHasHan || isHan(character))
            result.append(character)
            index += 1
        }
        return result
    }

    private static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func isKanaOrHangul(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
    }
}
