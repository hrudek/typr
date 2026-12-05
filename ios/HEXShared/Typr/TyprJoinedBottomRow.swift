import CoreGraphics

/// Typr: with Settings › Typr › Joined space and Typr key on, the bottom row always reads
/// [… space | Typr] [field keys …] [return …]. The keys a field adds right of space (a URL
/// field's `.` and `/`, an email field's `@` and `.`, web search's `.`, Labs' period) move
/// past the Typr key, so none of them splits the joined unit (`TyprJoinedSpaceKey`). Where the
/// row runs short, those keys narrow first, down to `minimumExtraKeys`, so the space bar keeps
/// `minimumSpaceKeys`. One rule for every field, page, language and layout builder.
nonisolated enum TyprJoinedBottomRow {
    /// The joined unit's space bar, in letter keys: the unit is never narrower than
    /// `minimumUnitWidth` while the field's keys can still give way.
    static let minimumSpaceKeys: CGFloat = 1.5
    /// How narrow a field key (`.`, `/`, `@`) may get to keep the space bar's minimum, in letter keys.
    static let minimumExtraKeys: CGFloat = 0.75

    nonisolated(unsafe) static var enabledOverride: Bool?
    static var isEnabled: Bool { enabledOverride ?? TyprSettings.shared.joinedSpaceKey }

    /// The narrowest the joined unit gets while the field's keys can still narrow.
    static func minimumUnitWidth(keyWidth: CGFloat, gap: CGFloat, typrWidth: CGFloat) -> CGFloat {
        minimumSpaceKeys * keyWidth + gap + typrWidth
    }

    /// `row`'s frames with the Typr key moved right beside the space bar on its left and the
    /// typed keys between or after them placed after it; nil when nothing moves (off, no Typr
    /// key right of a space bar, or no such keys). The keys after those (return, hide) keep
    /// their frames unless the row ran past `right`, when they end at it.
    static func arranged(
        _ row: [(kind: KeyKind, frame: CGRect)],
        right: CGFloat,
        keyWidth: CGFloat,
        gap: CGFloat,
        enabled: Bool = TyprJoinedBottomRow.isEnabled
    ) -> [CGRect]? {
        guard enabled, let typr = row.firstIndex(where: { $0.kind == .hex }),
              let space = row.indices
                  .filter({ row[$0].kind == .space && row[$0].frame.maxX <= row[typr].frame.minX })
                  .max(by: { row[$0].frame.minX < row[$1].frame.minX })
        else { return nil }
        let start = row[space].frame.minX
        let after = row.indices
            .filter { $0 != typr && row[$0].frame.minX > start }
            .sorted { row[$0].frame.minX < row[$1].frame.minX }
        let extras = Array(after.prefix { isTyped(row[$0].kind) })
        guard !extras.isEmpty else { return nil }

        var frames = row.map(\.frame)
        let tail = after.dropFirst(extras.count)
        let overflow = max(0, (tail.map { frames[$0].maxX }.max() ?? 0) - right)
        for i in tail { frames[i].origin.x -= overflow }
        let end = tail.first.map { frames[$0].minX - gap } ?? right

        let typrW = frames[typr].width
        var widths = extras.map { frames[$0].width }
        var spaceW = end - start - typrW - widths.reduce(0, +) - CGFloat(extras.count + 1) * gap
        let floor = minimumExtraKeys * keyWidth
        let give = widths.map { max(0, $0 - floor) }.reduce(0, +)
        let take = min(give, max(0, minimumSpaceKeys * keyWidth - spaceW))
        if take > 0 {
            widths = widths.map { $0 - max(0, $0 - floor) / give * take }
            spaceW += take
        }

        frames[space].size.width = spaceW
        var x = start + spaceW + gap
        frames[typr].origin.x = x
        x += typrW + gap
        for (i, w) in zip(extras, widths) {
            frames[i].origin.x = x
            frames[i].size.width = w
            x += w + gap
        }
        let moved = zip(frames, row).contains { abs($0.minX - $1.frame.minX) > 0.001 || abs($0.width - $1.frame.width) > 0.001 }
        return moved ? frames : nil
    }

    private static func isTyped(_ kind: KeyKind) -> Bool {
        if case .character = kind { return true }
        return false
    }

    /// The iPhone's rows (`KeyboardLayout.buildKeys`): its bottom row.
    static func arrange(
        _ drawn: inout [(kind: KeyKind, row: Int, frame: CGRect, label: String, shifted: String?)],
        right: CGFloat, keyWidth: CGFloat, gap: CGFloat
    ) {
        let indices = drawn.indices.filter { drawn[$0].row == 3 }
        guard let frames = arranged(indices.map { (drawn[$0].kind, drawn[$0].frame) }, right: right, keyWidth: keyWidth, gap: gap)
        else { return }
        for (i, frame) in zip(indices, frames) { drawn[i].frame = frame }
    }

    /// The split keyboard's (`KeyboardLayout.buildSplitKeys`): its right half's bottom row.
    static func arrange(
        _ drawn: inout [(kind: KeyKind, row: Int, frame: CGRect, label: String, rightHalf: Bool, shifted: String?)],
        right: CGFloat, keyWidth: CGFloat, gap: CGFloat
    ) {
        let indices = drawn.indices.filter { drawn[$0].row == 3 && drawn[$0].rightHalf }
        guard let frames = arranged(indices.map { (drawn[$0].kind, drawn[$0].frame) }, right: right, keyWidth: keyWidth, gap: gap)
        else { return }
        for (i, frame) in zip(indices, frames) { drawn[i].frame = frame }
    }
}
