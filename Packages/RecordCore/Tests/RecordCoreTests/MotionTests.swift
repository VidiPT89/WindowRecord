import CoreGraphics
import Foundation
import Testing
@testable import RecordCore

struct AutoZoomTests {
    @Test func groupsClicksCloseInTimeAndPlace() {
        let blocks = AutoZoom.blocks(clicks: [Sample.click(5, 0.3, 0.3), Sample.click(6.5, 0.35, 0.32), Sample.click(20, 0.8, 0.8)], duration: 30)
        #expect(blocks.count == 2)
        #expect(blocks[0].start == 5 - ZoomDefaults.anticipation)
        #expect(blocks[0].end >= 6.5 + ZoomDefaults.minimumHold)
        #expect(blocks[1].focus == CGPoint(x: 0.8, y: 0.8))
    }

    @Test func joinsZoomsThatAreAlmostTogether() {
        let blocks = AutoZoom.blocks(clicks: [Sample.click(5, 0.1, 0.1), Sample.click(7.8, 0.9, 0.9)], duration: 30)
        #expect(blocks.count == 1)
    }

    @Test func handlesNoClicksAndShortRecordings() {
        #expect(AutoZoom.blocks(clicks: [], duration: 30).isEmpty)
        #expect(AutoZoom.blocks(clicks: [Sample.click(0.2, 0.5, 0.5)], duration: 0.5).isEmpty)
        for duration in [1.0, 1.4, 2.0] {
            for block in AutoZoom.blocks(clicks: [Sample.click(duration - 0.1, 0.5, 0.5)], duration: duration) {
                #expect(block.start >= 0 && block.end <= duration)
            }
        }
    }

    @Test func clicksOutsideTheContentAreIgnored() {
        #expect(AutoZoom.blocks(clicks: [Sample.click(5, 1.4, 0.5), Sample.click(9, 0.5, -0.2)], duration: 30).isEmpty)
    }

    @Test func generatingAgainKeepsManualZooms() {
        let manual = ZoomBlock(start: 4, end: 8, scale: 3, focus: CGPoint(x: 0.1, y: 0.1), isManual: true)
        let blocks = AutoZoom.blocks(clicks: [Sample.click(5, 0.5, 0.5), Sample.click(20, 0.5, 0.5)], duration: 30, keeping: [manual])
        #expect(blocks.count == 2)
        #expect(blocks[0] == manual)
        #expect(blocks == AutoZoom.blocks(clicks: [Sample.click(5, 0.5, 0.5), Sample.click(20, 0.5, 0.5)], duration: 30, keeping: blocks.filter(\.isManual)).map { block in
            blocks.first { $0.start == block.start } ?? block
        })
    }
}

struct ViewportTests {
    private let corner = Sample.events([Sample.click(3, 0.02, 0.03), Sample.click(9, 0.97, 0.99)],
                                       moves: (0..<700).map { Sample.click(Double($0) / 60, 0.5 + 0.6 * sin(Double($0) / 40), 0.5 + 0.6 * cos(Double($0) / 23)) })

    @Test(arguments: [CGSize(width: 1, height: 1), CGSize(width: 0.35, height: 1), CGSize(width: 1, height: 0.7)])
    func neverLeavesTheContent(base: CGSize) {
        let pointer = PointerPath(events: corner, duration: 12, smoothing: 0.5)
        let blocks = AutoZoom.blocks(clicks: corner.clicks, duration: 12, scale: 4)
        let path = ViewportPath(blocks: blocks, base: base, duration: 12, pointer: pointer)
        for step in 0..<1200 {
            let view = path.viewport(at: Double(step) / 100)
            #expect(view.minX >= -0.0001 && view.minY >= -0.0001 && view.maxX <= 1.0001 && view.maxY <= 1.0001)
        }
    }

    @Test func goesInAndOutWithoutOvershooting() {
        let block = ZoomBlock(start: 2, end: 8, scale: 2.5, focus: CGPoint(x: 0.3, y: 0.3), followsPointer: false)
        let path = ViewportPath(blocks: [block], base: CGSize(width: 1, height: 1), duration: 10, pointer: nil)
        #expect(path.scale(at: 1.9) == 1)
        #expect(path.scale(at: 2 + ZoomDefaults.transition) == 2.5)
        #expect(path.scale(at: 5) == 2.5)
        #expect(path.scale(at: 8.1) == 1)
        var last = 1.0
        for step in 0...70 {
            let scale = path.scale(at: 2 + Double(step) / 100)
            #expect(scale >= last && scale <= 2.5)
            last = scale
        }
    }

    @Test func touchingZoomsFlowIntoEachOther() {
        let blocks = [ZoomBlock(start: 1, end: 4, scale: 3, focus: CGPoint(x: 0.3, y: 0.3)), ZoomBlock(start: 4, end: 8, scale: 1.5, focus: CGPoint(x: 0.7, y: 0.7))]
        let path = ViewportPath(blocks: blocks, base: CGSize(width: 1, height: 1), duration: 10, pointer: nil)
        var last = path.scale(at: 3.5)
        for step in 0...200 {
            let scale = path.scale(at: 3.5 + Double(step) / 100)
            #expect(abs(scale - last) < 0.08 && scale >= 1.49)
            last = scale
        }
    }

    @Test func staysStillWhileThePointerIsInTheComfortZone() {
        let moves = (0..<600).map { Sample.click(Double($0) / 60, 0.5 + 0.03 * sin(Double($0) / 10), 0.5) }
        let events = Sample.events([], moves: moves)
        let path = ViewportPath(blocks: [ZoomBlock(start: 1, end: 9, scale: 2, focus: CGPoint(x: 0.5, y: 0.5))], base: CGSize(width: 1, height: 1), duration: 10,
                                pointer: PointerPath(events: events, duration: 10, smoothing: 0.5))
        let first = path.viewport(at: 3)
        for step in 0..<40 { #expect(abs(path.viewport(at: 3 + Double(step) / 10).minX - first.minX) < 0.0001) }
    }
}

struct PointerTests {
    private static func jittery() -> EventTrack {
        var moves: [TimedPoint] = []
        for index in 0..<900 where index % 97 > 20 {
            let t = Double(index) / 90
            moves.append(Sample.click(t, 0.5 + 0.4 * sin(t * 2.3) + 0.01 * sin(Double(index) * 7), 0.5 + 0.35 * cos(t * 3.1)))
        }
        let clicks = [0.0, 0.31, 0.42, 2.2, 5.017, 5.3, 9.99].map { Sample.click($0, 0.5 + 0.4 * sin($0 * 2.3), 0.5 + 0.35 * cos($0 * 3.1) + 0.05) }
        return Sample.events(clicks, moves: moves)
    }

    @Test(arguments: [0.0, 0.3, 0.5, 1.0])
    func isExactlyOnEveryClick(smoothing: Double) throws {
        let events = Self.jittery()
        let path = try #require(PointerPath(events: events, duration: 10, smoothing: smoothing))
        for click in events.clicks {
            let position = path.position(at: click.t)
            #expect(abs(position.x - click.p.x) < 0.000001 && abs(position.y - click.p.y) < 0.000001)
        }
    }

    @Test func givesTheSameAnswerInAnyOrder() throws {
        let events = Self.jittery()
        let path = try #require(PointerPath(events: events, duration: 10, smoothing: 0.7))
        let times = (0..<500).map { Double($0) / 50 }
        let forwards = times.map(path.position)
        let backwards = Array(times.reversed().map(path.position).reversed())
        #expect(forwards == backwards)
        let again = try #require(PointerPath(events: events, duration: 10, smoothing: 0.7))
        #expect(times.map(again.position) == forwards)
    }

    @Test func movesWithoutJumps() throws {
        let path = try #require(PointerPath(events: Self.jittery(), duration: 10, smoothing: 0.5))
        for step in 0..<9990 {
            let a = path.position(at: Double(step) / 1000), b = path.position(at: Double(step + 1) / 1000)
            #expect(hypot(a.x - b.x, a.y - b.y) < 0.03)
        }
    }

    @Test func nothingToFollowWithoutAPointer() {
        #expect(PointerPath(events: EventTrack(), duration: 10, smoothing: 0.5) == nil)
    }
}

struct KeyTests {
    @Test func typedTextIsNeverShown() {
        let text = "abcxyzABCçéã0123456789!?@#€ .,;-_"
        for character in text {
            for modifiers: KeyFilter.Modifiers in [[], [.shift], [.option], [.option, .shift]] {
                #expect(KeyFilter.display(keyCode: 0, character: String(character), modifiers: modifiers) == nil)
            }
        }
        #expect(KeyFilter.display(keyCode: 49, character: " ", modifiers: []) == nil)
        #expect(KeyFilter.display(keyCode: 0, character: "pasted words", modifiers: [.command]) == nil)
    }

    @Test func shortcutsAndSpecialKeysAre() {
        #expect(KeyFilter.display(keyCode: 1, character: "s", modifiers: [.command]) == "⌘ S")
        #expect(KeyFilter.display(keyCode: 6, character: "z", modifiers: [.command, .shift]) == "⇧ ⌘ Z")
        #expect(KeyFilter.display(keyCode: 53, character: nil, modifiers: []) == "esc")
        #expect(KeyFilter.display(keyCode: 49, character: " ", modifiers: [.control]) == "⌃ ␣")
    }
}
