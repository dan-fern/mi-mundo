import MiMundoCore
import XCTest
@testable import MiMundo

/// Which colours each bundled flag has, as the drawing pad hints and the
/// grader marks them (`flag_main_colours`, from the picture at full size).
/// Written down on purpose: a new picture or a new paint shade that changes
/// a flag's colours fails here, to be checked against the flag by eye.
@MainActor
final class FlagHintTests: XCTestCase {
    /// code:colours, in the paint box's order.
    private static let written = """
        ad:red,yellow,blue ae:red,green,white,black af:red,green,black ag:red,blue,white,black
        ai:red,blue,white al:red,black am:red,orange,blue ao:red,black aq:lightblue,white ar:lightblue,white
        as:red,blue,white at:red,white au:red,blue,white aw:yellow,lightblue ax:red,yellow,blue
        az:red,green,lightblue ba:yellow,blue bb:yellow,blue bd:red,green be:red,yellow,black bf:red,green
        bg:red,green,white bh:red,white bi:red,green,white bj:red,yellow,green bl:red,blue,white
        bm:red,blue,white bn:red,yellow,white,black bo:red,yellow,green br:yellow,green,blue
        bs:yellow,lightblue,black bt:orange,yellow,white bw:lightblue,white,black by:red,green,white
        bz:red,blue,white ca:red,white cd:red,yellow,lightblue cf:red,yellow,green,blue,white
        cg:red,yellow,green ch:red,white ci:orange,green,white ck:red,blue,white cl:red,blue,white
        cm:red,yellow,green cn:red co:red,yellow,blue cr:red,blue,white cu:red,blue,white cv:red,blue,white
        cw:yellow,blue cy:orange,white cz:red,blue,white de:red,yellow,black dj:green,lightblue,white
        dk:red,white dm:red,yellow,green,white,black do:red,blue,white dz:red,green,white ec:red,yellow,blue
        ee:blue,white,black eg:red,white,black eh:red,green,white,black er:red,yellow,green,lightblue
        es:red,yellow et:red,yellow,green,blue fi:blue,white fj:red,lightblue,white fk:red,blue,white
        fm:lightblue fo:red,blue,white fr:red,blue,white ga:yellow,green,blue gb:red,blue,white
        gd:red,yellow,green ge:red,white gg:red,yellow,white gh:red,yellow,green gl:red,white
        gm:red,green,blue,white gn:red,yellow,green gq:red,green,blue,white gr:blue,white gs:red,blue,white
        gt:lightblue,white gu:red,lightblue,blue gw:red,yellow,green gy:red,yellow,green,white hk:red,white
        hm:red,blue,white hn:blue,white hr:red,blue,white ht:red,blue,white hu:red,green,white id:red,white
        ie:orange,green,white il:blue,white im:red in:orange,green,white io:red,blue,white iq:red,white,black
        ir:red,green,white is:red,blue,white it:red,green,white je:red,white jm:yellow,green,black
        jo:red,green,white,black jp:red,white ke:red,green,white,black kg:red,yellow kh:red,blue,white
        ki:red,yellow,blue,white km:red,yellow,green,blue,white kn:red,yellow,green,black kp:red,blue,white
        kr:red,blue,white,black kw:red,green,white,black ky:red,blue,white kz:yellow,lightblue
        la:red,blue,white lb:red,green,white lc:yellow,lightblue li:red,blue lk:maroon,orange,yellow,green
        lr:red,blue,white ls:green,blue,white lt:red,yellow,green lu:red,lightblue,white lv:maroon,white
        ly:red,green,black ma:red mc:red,white md:red,yellow,blue me:red,yellow mf:red,blue,white
        mg:red,green,white mh:orange,blue,white mk:red,yellow ml:red,yellow,green mm:red,yellow,green,white
        mn:red,yellow,blue mo:green,white mp:lightblue,blue,white mr:red,green ms:red,lightblue,blue,white
        mt:red,white mu:red,yellow,green,blue mv:red,green mw:red,green,black mx:red,green,white
        my:red,blue,white mz:red,yellow,green,black na:red,green,blue,white nc:red,yellow,green,blue
        ne:orange,green,white nf:green,white ng:green,white ni:blue,white nl:red,blue,white no:red,blue,white
        np:red,blue,white nr:yellow,blue nu:red,yellow,blue,white nz:red,blue,white om:red,green,white
        pa:red,blue,white pe:red,white pf:red,white pg:red,black ph:red,blue,white pk:green,white pl:red,white
        pm:red,blue,white pn:red,blue,white pr:red,blue,white ps:red,green,white,black pt:red,green
        pw:yellow,lightblue py:red,blue,white qa:maroon,white ro:red,yellow,blue rs:red,blue,white
        ru:red,blue,white rw:yellow,green,lightblue sa:green,white sb:yellow,green,blue
        sc:red,yellow,green,blue,white sd:red,green,white,black se:yellow,blue sg:red,white sh:red,blue,white
        si:red,blue,white sk:red,blue,white sl:green,blue,white sm:lightblue,white sn:red,yellow,green
        so:lightblue sr:red,green,white ss:red,green,lightblue,black st:red,yellow,green sv:blue,white
        sx:red,blue,white sy:green,white,black sz:red,yellow,blue,white,black tc:red,blue,white
        td:red,yellow,blue tf:red,blue,white tg:red,yellow,green th:red,blue,white tj:red,green,white
        tl:red,yellow,black tm:red,green tn:red,white to:red,white tr:red,white tt:red,white,black
        tv:red,lightblue,white tw:red,blue tz:yellow,green,lightblue,black ua:yellow,blue ug:red,yellow,black
        us:red,blue,white uy:blue,white uz:green,lightblue,white va:yellow,white vc:yellow,green,blue
        ve:red,yellow,blue vg:red,green,blue,white vi:yellow,white vn:red,yellow vu:red,yellow,green,black
        wf:red,blue,white ws:red,blue xk:yellow,blue ye:red,white,black za:red,green,blue,white,black
        zm:red,orange,green,black zw:red,yellow,green,white,black
        """

    func testEveryFlagIsHintedWithTheColoursWrittenDown() {
        let written = Self.written.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = UIImage.flagCodes.map { code in
            "\(code):\(FlagGrid.mainColours(asset: "flag-\(code)").joined(separator: ","))"
        }
        XCTAssertEqual(found.count, written.count)
        XCTAssertEqual(Set(found).subtracting(written).sorted(), [], "not as written down")
    }

    /// Dominica is a cross of yellow, black and white with a disc on it: the
    /// disc on plain green is not the flag, nor half of it.
    func testDominicaWithoutItsCrossEarnsNothing() throws {
        let red = try paint("red"), green = try paint("green")
        let disc = grid { x, y in
            let (dx, dy) = (Double(x) - 23.5, Double(y) - 17.5)
            return dx * dx + dy * dy < 100 ? red : green
        }
        XCTAssertEqual(grade("dm", disc).credit, .none)
    }

    /// The temple and the shield have no outline to mask them out, and
    /// needn't be drawn: plain bands are right.
    func testCambodiaAndEswatiniAreRightAsPlainBands() throws {
        let red = try paint("red"), blue = try paint("blue"), yellow = try paint("yellow")
        let cambodia = grid { _, y in y < 9 || y >= 27 ? blue : red }
        XCTAssertEqual(grade("kh", cambodia).credit, .full)
        // Blue 3, yellow 1, red 8, yellow 1, blue 3 of the height's 16.
        let eswatini = grid { _, y in
            let part = y * 16 / FlagGrid.height
            if part < 3 || part >= 13 { return blue }
            return part < 4 || part >= 12 ? yellow : red
        }
        XCTAssertEqual(grade("sz", eswatini).credit, .full)
    }

    func testBruneiIsRightWithoutItsCrest() throws {
        let red = try paint("red"), yellow = try paint("yellow")
        let bare = FlagGrid.reference(asset: "flag-bn").map { $0 == red ? yellow : $0 }
        XCTAssertEqual(grade("bn", bare).credit, .full)
    }

    /// The hinted colours and a white temple: no colour the flag doesn't
    /// have is asked for.
    func testCambodiaWithItsTempleIsRight() throws {
        let red = try paint("red"), blue = try paint("blue"), white = try paint("white")
        let drawing = grid { x, y in
            if y < 9 || y >= 27 { return blue }
            return (16..<32).contains(x) && (13..<24).contains(y) ? white : red
        }
        let result = grade("kh", drawing)
        XCTAssertEqual(result.credit, .full, "\(result.missingColours)")
    }

    /// Dominica sampled onto the grid without the blur of shrinking: every
    /// colour is one of the flag's own, and nothing blurred is missed.
    func testDominicaUnblurredIsRight() throws {
        let image = try XCTUnwrap(UIImage(named: "flag-dm"))
        let sharp = FlagGrid.classify { context, size in
            context.interpolationQuality = .none
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let result = grade("dm", sharp)
        XCTAssertEqual(result.credit, .full, "\(result.missingColours)")
    }

    /// Kiribati's waves don't have to be counted: a red top over two or
    /// three white and blue bands is right.
    func testTwoOrThreeBandsAreEnoughForKiribati() throws {
        let red = try paint("red"), white = try paint("white"), blue = try paint("blue")
        for bands in [2, 3] {
            let drawing = grid { _, y in
                let half = FlagGrid.height / 2
                if y < half { return red }
                return ((y - half) * bands / half) % 2 == 0 ? white : blue
            }
            let result = grade("ki", drawing)
            XCTAssertEqual(result.credit, .full, "\(bands) bands: \(result.scorePercent)% \(result.missingColours) \(result.extraColours) \(FlagGrid.mainColours(asset: "flag-ki"))")
        }
    }

    private func paint(_ name: String) throws -> UInt8 {
        UInt8(try XCTUnwrap(flagPalette().firstIndex(of: name)))
    }

    private func grid(_ colour: (Int, Int) -> UInt8) -> [UInt8] {
        (0..<FlagGrid.width * FlagGrid.height).map { colour($0 % FlagGrid.width, $0 / FlagGrid.width) }
    }

    private func grade(_ code: String, _ drawing: [UInt8]) -> FreehandGrade {
        let asset = "flag-\(code)"
        return gradeFreehand(flag: code, reference: Data(FlagGrid.reference(asset: asset)),
                             mainColours: FlagGrid.mainColours(asset: asset), drawing: Data(drawing),
                             outline: Data(FlagGrid.outline(FlagOutlines.spec(code: code))),
                             width: UInt32(FlagGrid.width), height: UInt32(FlagGrid.height))
    }
}
