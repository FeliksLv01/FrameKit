import Foundation
import FrameKitNode
import Testing

struct VirtualListLayoutTests {
    private typealias Layout = VirtualListLayout<Int>

    private func viewport(_ y: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: 0, y: y, width: 300, height: height)
    }

    @Test func emptyDocumentsAndPaddingNeverExposeRows() {
        let empty = Layout(rows: [], width: 300, top: 8, bottom: 12)
        #expect(empty.contentSize == CGSize(width: 300, height: 20))
        #expect(empty.index(for: 0) == nil)
        #expect(empty.visibleRange(in: viewport(-20, 120)).isEmpty)

        var single = Layout(rows: [.init(id: 4, height: 0)], width: 300, top: 8, bottom: 12)
        #expect(single.visibleRange(in: viewport(0, 50)).isEmpty)
        single.updateHeights([0: 21.5])
        #expect(single.frame(at: 0) == viewport(8, 21.5))
        #expect(single.contentSize.height == 41.5)
        #expect(single.visibleRange(in: viewport(0, 8)).isEmpty)
        #expect(single.visibleRange(in: viewport(29.5, 50)).isEmpty)
        #expect(single.visibleRange(in: viewport(12, 0)).isEmpty)
        #expect(single.visibleRange(in: viewport(10, 2).offsetBy(dx: 300, dy: 0)).isEmpty)
        #expect(single.visibleRange(in: viewport(-20, 30)) == 0..<1)
        #expect(single.anchoredOrigin(index: 0, offset: -50, viewportHeight: 100) == 0)
    }

    @Test func exactEdgesSkipCollapsedRowsInBothDirections() {
        let heights: [CGFloat] = [0, 0, 11.5, 0, 0, 13, 9, 0, 0]
        var layout = Layout(rows: heights.enumerated().map { .init(id: $0.offset, height: $0.element) },
                            width: 300, top: 6, bottom: 3)
        #expect(layout.visibleRange(in: viewport(0, 60)) == 2..<7)
        #expect(layout.visibleRange(in: viewport(6, 11.5)) == 2..<3)
        #expect(layout.visibleRange(in: viewport(17.5, 13)) == 5..<6)
        #expect(layout.visibleRange(in: viewport(30.5, 20)) == 6..<7)
        #expect(layout.visibleRange(in: viewport(17.25, 0.5)) == 2..<6)
        layout.updateHeights([2: 0, 5: 0, 6: 0])
        #expect(layout.visibleRange(in: viewport(-20, 120)).isEmpty)
        layout.updateHeights([8: 11.5])
        #expect(layout.visibleRange(in: viewport(6, 11.5)) == 8..<9)
    }

    @Test func equalTotalHeightChangesMoveIntermediateRowsWithoutChangingIdentity() {
        var layout = Layout(rows: [.init(id: 20, height: 10), .init(id: 10, height: 30), .init(id: 30, height: 40)],
                            width: 300, top: 5, bottom: 4)
        let original = layout
        layout.updateHeights([0: 30, 2: 20])
        #expect(layout.contentSize == original.contentSize)
        #expect(layout.index(for: 10) == 1)
        #expect(layout.rows[2] == Layout.Row(id: 30, height: 20))
        #expect(layout.frame(at: 1) == viewport(35, 30))
        #expect(layout.frame(at: 2) == viewport(65, 20))
        #expect(layout.visibleRange(in: viewport(15, 20)) == 0..<1)
        #expect(original.visibleRange(in: viewport(15, 20)) == 1..<2)
        #expect(original.rows[2].height == 40)
    }

    @Test func prependAndHeightUpdatesKeepTheAnchorUntilItReachesAnEdge() throws {
        let rows = (10..<20).map { Layout.Row(id: $0, height: 35) }
        let first = Layout(rows: rows, width: 300, top: 10)
        let offset = first.frame(at: 2).minY - 90
        var next = Layout(rows: [.init(id: 8, height: 18), .init(id: 9, height: 50)] + rows,
                          width: 300, top: 10, bottom: 20)
        next.updateHeights([0: 23.5, 1: 40])
        let index = try #require(next.index(for: first.rows[2].id))
        let origin = next.anchoredOrigin(index: index, offset: offset, viewportHeight: 110)
        #expect(origin == 153.5)
        #expect(next.frame(at: index).minY - origin == offset)
        #expect(next.anchoredOrigin(index: 0, offset: 35, viewportHeight: 110) == 0)
        #expect(next.anchoredOrigin(index: 11, offset: -5, viewportHeight: 110) == next.contentSize.height - 110)
    }

    @Test func sparseUpdatesAgreeWithLinearGeometryAcrossTreeBoundaries() {
        for count in [2, 3, 7, 8, 9, 63, 64, 65, 257] {
            var heights = (0..<count).map { CGFloat(($0 * 17) % 15) / 2 }
            var layout = Layout(rows: heights.enumerated().map { .init(id: $0.offset, height: $0.element) },
                                width: 300, top: 9, bottom: 7)
            for step in 0..<16 {
                let index = (step * 31 + 7) % count
                heights[index] = step.isMultiple(of: 3) ? 0 : CGFloat(step * 3) / 4
                layout.updateHeights([index: heights[index]])
                var y: CGFloat = 9
                var expected: [CGRect] = []
                for height in heights {
                    expected.append(viewport(y, height))
                    y += height
                }
                #expect(layout.contentSize.height == y + 7)
                #expect(layout.frame(at: index) == expected[index])
                let edge = expected[index].maxY
                for rect in [viewport(edge, 25), viewport(edge - 25, 25), viewport(edge - 1, 2)] {
                    let hits = expected.indices.filter {
                        let frame = expected[$0]
                        return frame.height > 0 && frame.minY < rect.maxY && frame.maxY > rect.minY
                    }
                    let range = layout.visibleRange(in: rect)
                    #expect(range.first == hits.first)
                    #expect(range.last == hits.last)
                }
            }
        }
    }
}
