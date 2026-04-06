import Foundation
import SwiftUI

/// A simplified VT100/xterm terminal state machine.
/// Renders raw PTY output into an AttributedString by simulating a character grid.
/// Handles cursor movement, screen clearing, alternate screen, and SGR colors.
final class TerminalState {

    // MARK: - Color

    enum TermColor: Equatable {
        case indexed(Int)
        case rgb(UInt8, UInt8, UInt8)

        var color: Color {
            switch self {
            case .indexed(let n): return Self.indexed(n)
            case .rgb(let r, let g, let b):
                return Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
            }
        }

        private static func indexed(_ n: Int) -> Color {
            if n < 16 {
                let table: [(Double, Double, Double)] = [
                    (0.05, 0.05, 0.05), (0.80, 0.10, 0.10), (0.10, 0.70, 0.10), (0.80, 0.70, 0.00),
                    (0.20, 0.40, 0.90), (0.70, 0.10, 0.70), (0.10, 0.70, 0.80), (0.80, 0.80, 0.80),
                    (0.40, 0.40, 0.40), (1.00, 0.30, 0.30), (0.30, 1.00, 0.30), (1.00, 1.00, 0.30),
                    (0.40, 0.60, 1.00), (1.00, 0.30, 1.00), (0.30, 1.00, 1.00), (1.00, 1.00, 1.00),
                ]
                let (r, g, b) = table[n]
                return Color(red: r, green: g, blue: b)
            }
            if n < 232 {
                let i = n - 16
                func v(_ x: Int) -> Double { x == 0 ? 0.0 : (55.0 + Double(x) * 40.0) / 255.0 }
                return Color(red: v(i / 36), green: v((i / 6) % 6), blue: v(i % 6))
            }
            let lv = (8.0 + Double(n - 232) * 10) / 255
            return Color(white: lv)
        }
    }

    // MARK: - Cell

    struct CellStyle: Equatable {
        var fg: TermColor? = nil
        var bold = false
        var underline = false
    }

    struct Cell: Equatable {
        var char: Character = " "
        var style = CellStyle()
    }

    // MARK: - Terminal state

    private let cols: Int
    private let rows: Int

    private var normalGrid: [[Cell]]
    private var altGrid: [[Cell]]
    private var useAlt = false

    private var grid: [[Cell]] {
        get { useAlt ? altGrid : normalGrid }
        set { if useAlt { altGrid = newValue } else { normalGrid = newValue } }
    }

    private var curRow = 0, curCol = 0
    private var savedRow = 0, savedCol = 0
    private var currentStyle = CellStyle()

    // Accumulated rendered lines from previously cleared screens
    private var scrollback = AttributedString()

    // Parser state
    private enum PS { case normal, esc, csi, osc, charset }
    private var ps = PS.normal
    private var buf = ""

    // MARK: - Init

    init(cols: Int = 80, rows: Int = 24) {
        self.cols = cols
        self.rows = rows
        normalGrid = Self.blank(cols: cols, rows: rows)
        altGrid    = Self.blank(cols: cols, rows: rows)
    }

    private static func blank(cols: Int, rows: Int) -> [[Cell]] {
        Array(repeating: Array(repeating: Cell(), count: cols), count: rows)
    }

    // MARK: - Feed

    func process(_ s: String) {
        for scalar in s.unicodeScalars { feed(scalar) }
    }

    private func feed(_ s: Unicode.Scalar) {
        switch ps {
        case .normal:  handleNormal(s)
        case .esc:     handleEsc(s)
        case .csi:     handleCSI(s)
        case .osc:     handleOSC(s)
        case .charset: ps = .normal  // consume and ignore charset designator char
        }
    }

    // MARK: - Normal characters

    private func handleNormal(_ s: Unicode.Scalar) {
        switch s.value {
        case 0x1B: ps = .esc; buf = ""
        case 0x0D: curCol = 0
        case 0x0A: lineFeed()
        case 0x08: if curCol > 0 { curCol -= 1 }
        case 0x07: break  // BEL
        case 0x09: curCol = min((curCol / 8 + 1) * 8, cols - 1)  // TAB
        case 0x00...0x1F, 0x7F: break  // other controls
        default: putChar(Character(s))
        }
    }

    private func lineFeed() {
        curRow += 1
        if curRow >= rows { scrollUp() }
    }

    private func scrollUp() {
        if !useAlt {
            let line = renderRow(grid[0])
            scrollback.append(line)
            scrollback.append(AttributedString("\n"))
        }
        grid.removeFirst()
        grid.append(Array(repeating: Cell(), count: cols))
        curRow = rows - 1
    }

    private func putChar(_ c: Character) {
        guard curRow >= 0 && curRow < rows else { return }
        let c2 = min(curCol, cols - 1)
        grid[curRow][c2] = Cell(char: c, style: currentStyle)
        curCol += 1
        if curCol >= cols { curCol = 0; lineFeed() }
    }

    // MARK: - Escape sequences

    private func handleEsc(_ s: Unicode.Scalar) {
        switch s.value {
        case 0x5B: ps = .csi; buf = ""            // '['  CSI
        case 0x5D, 0x50: ps = .osc; buf = ""      // ']' OSC  'P' DCS
        case 0x4D:                                  // 'M' reverse index
            if curRow > 0 { curRow -= 1 }
            ps = .normal
        case 0x37: savedRow = curRow; savedCol = curCol; ps = .normal  // '7' save
        case 0x38: curRow = savedRow; curCol = savedCol; ps = .normal  // '8' restore
        case 0x63: fullReset(); ps = .normal                            // 'c' full reset
        case 0x28, 0x29, 0x2A, 0x2B: ps = .charset  // charset designators
        default: ps = .normal
        }
    }

    private func handleCSI(_ s: Unicode.Scalar) {
        if s.value >= 0x40 && s.value <= 0x7E {
            dispatchCSI(Character(s))
            ps = .normal; buf = ""
        } else {
            buf.append(Character(s))
        }
    }

    private func handleOSC(_ s: Unicode.Scalar) {
        if s.value == 0x07 { ps = .normal }       // BEL ends OSC
        else if s.value == 0x1B { ps = .esc }     // ESC starts new sequence (ESC \ ending)
    }

    // MARK: - CSI dispatch

    private func dispatchCSI(_ cmd: Character) {
        var b = buf
        var flag: Character? = nil
        if let f = b.first, "?>=!<".contains(f) { flag = f; b = String(b.dropFirst()) }

        let parts = b.split(separator: ";", omittingEmptySubsequences: false).map { String($0) }

        func p(_ i: Int, _ def: Int = 1) -> Int {
            guard i < parts.count, let v = Int(parts[i]), v > 0 else { return def }
            return v
        }
        func p0(_ i: Int, _ def: Int = 0) -> Int {
            guard i < parts.count, let v = Int(parts[i]) else { return def }
            return v
        }

        switch cmd {
        // Cursor movement
        case "A": curRow = clampR(curRow - p(0))
        case "B": curRow = clampR(curRow + p(0))
        case "C": curCol = clampC(curCol + p(0))
        case "D": curCol = clampC(curCol - p(0))
        case "E": curRow = clampR(curRow + p(0)); curCol = 0
        case "F": curRow = clampR(curRow - p(0)); curCol = 0
        case "G": curCol = clampC(p(0) - 1)
        case "H", "f":
            let r = parts.count > 0 ? (Int(parts[0]) ?? 1) : 1
            let c = parts.count > 1 ? (Int(parts[1]) ?? 1) : 1
            curRow = clampR(r - 1); curCol = clampC(c - 1)

        // Erase in display
        case "J":
            switch p0(0) {
            case 0:
                for c in curCol..<cols { grid[curRow][c] = Cell() }
                for r in (curRow + 1)..<rows { grid[r] = Array(repeating: Cell(), count: cols) }
            case 1:
                for r in 0..<curRow { grid[r] = Array(repeating: Cell(), count: cols) }
                for c in 0...min(curCol, cols - 1) { grid[curRow][c] = Cell() }
            case 2, 3:
                if !useAlt { saveGridToScrollback() }
                grid = Self.blank(cols: cols, rows: rows)
                curRow = 0; curCol = 0
            default: break
            }

        // Erase in line
        case "K":
            switch p0(0) {
            case 0: for c in curCol..<cols { grid[curRow][c] = Cell() }
            case 1: for c in 0...min(curCol, cols - 1) { grid[curRow][c] = Cell() }
            case 2: grid[curRow] = Array(repeating: Cell(), count: cols)
            default: break
            }

        // Insert/delete lines
        case "L":
            let n = p(0)
            for _ in 0..<n {
                grid.insert(Array(repeating: Cell(), count: cols), at: curRow)
                if grid.count > rows { grid.removeLast() }
            }
        case "M":
            let n = p(0)
            for _ in 0..<n {
                if curRow < grid.count { grid.remove(at: curRow) }
                grid.append(Array(repeating: Cell(), count: cols))
            }

        // Delete/erase characters
        case "P":
            let n = min(p(0), cols - curCol)
            grid[curRow].removeSubrange(curCol..<(curCol + n))
            grid[curRow].append(contentsOf: Array(repeating: Cell(), count: n))
        case "X":
            for c in curCol..<min(curCol + p(0), cols) { grid[curRow][c] = Cell() }

        // SGR (colors/style)
        case "m":
            let codes = parts.compactMap { Int($0) }
            applySGR(codes.isEmpty ? [0] : codes)

        // Private mode set/reset
        case "h" where flag == "?":
            for m in parts.compactMap({ Int($0) }) {
                if m == 1049 || m == 47 || m == 1047 { enterAltScreen() }
            }
        case "l" where flag == "?":
            for m in parts.compactMap({ Int($0) }) {
                if m == 1049 || m == 47 || m == 1047 { exitAltScreen() }
            }

        case "s": savedRow = curRow; savedCol = curCol
        case "u": curRow = savedRow; curCol = savedCol

        default: break
        }
    }

    private func clampR(_ v: Int) -> Int { max(0, min(rows - 1, v)) }
    private func clampC(_ v: Int) -> Int { max(0, min(cols - 1, v)) }

    // MARK: - Alternate screen

    private func enterAltScreen() {
        guard !useAlt else { return }
        savedRow = curRow; savedCol = curCol
        useAlt = true
        altGrid = Self.blank(cols: cols, rows: rows)
        curRow = 0; curCol = 0
    }

    private func exitAltScreen() {
        guard useAlt else { return }
        useAlt = false
        curRow = savedRow; curCol = savedCol
    }

    private func saveGridToScrollback() {
        for r in grid {
            let line = renderRow(r)
            scrollback.append(line)
            scrollback.append(AttributedString("\n"))
        }
    }

    private func fullReset() {
        normalGrid = Self.blank(cols: cols, rows: rows)
        altGrid    = Self.blank(cols: cols, rows: rows)
        useAlt = false; currentStyle = CellStyle()
        curRow = 0; curCol = 0; savedRow = 0; savedCol = 0
    }

    // MARK: - SGR (Select Graphic Rendition)

    private func applySGR(_ codes: [Int]) {
        var i = 0
        while i < codes.count {
            switch codes[i] {
            case 0:  currentStyle = CellStyle()
            case 1:  currentStyle.bold = true
            case 4:  currentStyle.underline = true
            case 22: currentStyle.bold = false
            case 24: currentStyle.underline = false
            case 30: currentStyle.fg = .indexed(0)
            case 31: currentStyle.fg = .indexed(1)
            case 32: currentStyle.fg = .indexed(2)
            case 33: currentStyle.fg = .indexed(3)
            case 34: currentStyle.fg = .indexed(4)
            case 35: currentStyle.fg = .indexed(5)
            case 36: currentStyle.fg = .indexed(6)
            case 37: currentStyle.fg = .indexed(7)
            case 39: currentStyle.fg = nil
            case 90: currentStyle.fg = .indexed(8)
            case 91: currentStyle.fg = .indexed(9)
            case 92: currentStyle.fg = .indexed(10)
            case 93: currentStyle.fg = .indexed(11)
            case 94: currentStyle.fg = .indexed(12)
            case 95: currentStyle.fg = .indexed(13)
            case 96: currentStyle.fg = .indexed(14)
            case 97: currentStyle.fg = .indexed(15)
            case 38:
                if i + 1 < codes.count {
                    if codes[i + 1] == 5, i + 2 < codes.count {
                        currentStyle.fg = .indexed(codes[i + 2]); i += 2
                    } else if codes[i + 1] == 2, i + 4 < codes.count {
                        currentStyle.fg = .rgb(
                            UInt8(min(255, codes[i + 2])),
                            UInt8(min(255, codes[i + 3])),
                            UInt8(min(255, codes[i + 4]))
                        ); i += 4
                    }
                }
            case 48:  // background 256/RGB — skip params
                if i + 1 < codes.count {
                    i += (codes[i + 1] == 5) ? 2 : (codes[i + 1] == 2 ? 4 : 0)
                }
            default: break  // background colors, other codes
            }
            i += 1
        }
    }

    // MARK: - Rendering

    func toAttributedString() -> AttributedString {
        var result = scrollback
        let g = grid

        // Find last row that has any non-space character
        var lastRow = -1
        outer: for r in (0..<rows).reversed() {
            for c in 0..<cols {
                if g[r][c].char != " " { lastRow = r; break outer }
            }
        }

        guard lastRow >= 0 else { return result }

        // Render rows, collapsing consecutive blank lines to at most 1
        var consecutiveBlanks = 0
        for r in 0...lastRow {
            let line = renderRow(g[r])
            if line.characters.isEmpty {
                consecutiveBlanks += 1
                if consecutiveBlanks <= 1 {
                    result.append(AttributedString("\n"))
                }
            } else {
                consecutiveBlanks = 0
                result.append(line)
                if r < lastRow { result.append(AttributedString("\n")) }
            }
        }
        return result
    }

    private func renderRow(_ cells: [Cell]) -> AttributedString {
        // Find last non-space character
        var last = -1
        for i in (0..<cells.count).reversed() {
            if cells[i].char != " " { last = i; break }
        }
        guard last >= 0 else { return AttributedString() }

        var result = AttributedString()
        var i = 0
        while i <= last {
            let style = cells[i].style
            var text = ""
            while i <= last && cells[i].style == style {
                text.append(cells[i].char)
                i += 1
            }
            var part = AttributedString(text)
            if let fg = style.fg { part.foregroundColor = fg.color }
            if style.bold { part.font = Font.system(.body, design: .monospaced).bold() }
            if style.underline { part.underlineStyle = Text.LineStyle(pattern: .solid) }
            result.append(part)
        }
        return result
    }
}
