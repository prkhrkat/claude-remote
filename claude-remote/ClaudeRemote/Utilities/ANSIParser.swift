import Foundation
import SwiftUI

enum ANSIParser {
    static func parse(_ input: String) -> AttributedString {
        var result = AttributedString()
        var currentAttributes = AttributeContainer()
        var i = input.startIndex

        while i < input.endIndex {
            if input[i] == "\u{1b}" {
                let next = input.index(after: i)
                if next < input.endIndex && input[next] == "[" {
                    let paramStart = input.index(after: next)
                    var paramEnd = paramStart
                    while paramEnd < input.endIndex &&
                          (input[paramEnd].isNumber || input[paramEnd] == ";" ||
                           input[paramEnd] == "?" || input[paramEnd] == "<" ||
                           input[paramEnd] == "=" || input[paramEnd] == ">") {
                        paramEnd = input.index(after: paramEnd)
                    }
                    if paramEnd < input.endIndex {
                        let command = input[paramEnd]
                        if command == "m" {
                            let params = String(input[paramStart..<paramEnd])
                            currentAttributes = applySGR(params, to: currentAttributes)
                        }
                        i = input.index(after: paramEnd)
                    } else {
                        i = paramEnd
                    }
                } else {
                    i = next < input.endIndex ? input.index(after: next) : next
                }
            } else {
                var attributed = AttributedString(String(input[i]))
                attributed.mergeAttributes(currentAttributes)
                result.append(attributed)
                i = input.index(after: i)
            }
        }

        return result
    }

    private static func applySGR(_ params: String, to attrs: AttributeContainer) -> AttributeContainer {
        var attrs = attrs
        let codes = params.isEmpty ? [0] : params.split(separator: ";").compactMap { Int($0) }

        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0: attrs = AttributeContainer()
            case 1: attrs.font = .system(.body).bold()
            case 3: attrs.font = .system(.body).italic()
            case 4: attrs.underlineStyle = .single
            case 30: attrs.foregroundColor = .black
            case 31: attrs.foregroundColor = .red
            case 32: attrs.foregroundColor = .green
            case 33: attrs.foregroundColor = .yellow
            case 34: attrs.foregroundColor = .blue
            case 35: attrs.foregroundColor = .purple
            case 36: attrs.foregroundColor = .cyan
            case 37: attrs.foregroundColor = .white
            case 90: attrs.foregroundColor = .gray
            default: break
            }
            i += 1
        }
        return attrs
    }
}
