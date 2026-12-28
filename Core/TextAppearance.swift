import Foundation

struct TextAppearance: Equatable {
    var family = 0
    var paragraphSpacing = 0
    var firstLineIndent = 0
    var margin = 20
    var alignment = 0
    var background: UInt32?
    var foreground: UInt32?
    var horizontalMargin: Int { min(64, max(4, margin)) }
    var verticalMargin: Int { horizontalMargin + 4 }
}
