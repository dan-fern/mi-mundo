import MiMundoCore
import SwiftUI

/// Where the map is looking: which map point sits at the middle of the
/// visible area, and how far zoomed in (1 = whole world fits).
struct MapCamera: Equatable, Sendable {
    var center: CGPoint = .zero
    var zoom: CGFloat = 1
    /// The longitude in the middle of the map, in degrees: 0 is the usual
    /// map. Spinning changes it (the core's `map::spin`); it may pass ±180.
    var meridian: Double = 0

    // The Rust core's limits (`camera_zoom_limits`, kept by
    // `camera_clamped`), for the zoom buttons' enabled state.
    static let minZoom = CGFloat(cameraZoomLimits().min)
    static let maxZoom = CGFloat(cameraZoomLimits().max)
    /// Above this zoom the detailed (1:50m) outlines are drawn.
    static let fineDetailZoom: CGFloat = 2.5
}

/// Remembers each kid's map position while the app is running, so
/// switching players and back doesn't lose their place.
@MainActor
@Observable
final class MapCameraStore {
    private var cameras: [UUID: MapCamera] = [:]

    func camera(for profileID: UUID) -> MapCamera {
        cameras[profileID] ?? MapCamera()
    }

    func set(_ camera: MapCamera, for profileID: UUID) {
        cameras[profileID] = camera
    }
}

/// Screen layout the map has to work around: the floating top bar, and
/// anything else floating over it (the country card) that labels, pins
/// and stars should stay out from under.
struct MapInsets: Equatable {
    var top: CGFloat = 0
    /// Rects in the map view's coordinates.
    var avoid: [CGRect] = []
}

/// How a quiz marks a country on the map (requirements §3.2).
enum QuizMark: Equatable, Sendable {
    /// Still to answer: a bold border.
    case todo
    /// Finished: its result (UX review D3), filled and badged.
    case done(QuizResult)
    /// Parent stats (§5.2): how well the kid knows it. A country never asked
    /// has no mark, so it keeps its plain land colour.
    case mastery(Mastery)
}

/// Asks the map to move so a map rectangle fills the view. Change `token`
/// to ask again (the map also fits once when it first appears).
struct MapFit: Equatable {
    /// On the map centred on `meridian`.
    var rect: CGRect
    var meridian: Double = 0
    var token = 0
}

/// A wrong answer on the quiz map: the country asked about and the one picked.
struct MapMistake: Equatable {
    var asked: UInt32
    var picked: UInt32
}

/// Pan/zoom world map. No country names are drawn (quiz answers stay
/// hidden); tapping a country selects it, tapping the sea clears it.
struct WorldMapView: View {
    let atlas: Atlas
    @Binding var camera: MapCamera
    @Binding var selection: AtlasCountry?
    /// Set on each tap: true when the tapped country is on the right half of
    /// the screen, so the card opens on the left and never covers it.
    @Binding var cardOnLeadingSide: Bool
    var insets = MapInsets()
    var labelMode: MapLabelMode = .explore
    /// Picking mode (parents building a quiz): these countries are tinted,
    /// and a tap calls `onPick` instead of selecting and opening a card.
    var chosen: Set<UInt32> = []
    var onPick: ((AtlasCountry) -> Void)? = nil
    /// Draw country names (parents only: the kids' map never shows them).
    var showsCountryNames = false
    /// Quiz: draw only these countries' names (the ones already answered).
    var namedCountries: Set<UInt32>? = nil
    /// Quiz: targets and how they stand.
    var marks: [UInt32: QuizMark] = [:]
    /// Where to look: applied on appearing and whenever it changes.
    var fit: MapFit? = nil
    /// Quiz: while set, the picked country is outlined and named, and both are
    /// kept on screen (the map moves only if the picked one isn't already);
    /// then it goes back to where it was.
    var mistake: MapMistake? = nil
    /// Quiz: the countries still to do. A tap within a fingertip of one
    /// picks it even when it lands on a neighbour (San Marino in Italy),
    /// and the selection is drawn white with a heavy edge, not in the card's
    /// red (red means "all wrong" in a quiz).
    var quizTargets: Set<UInt32> = []
    /// Quiz: all its countries in the quiz's order (numbers the secret ones).
    var quizOrder: [UInt32] = []
    var quizHighlight = false
    /// Parent stats: what VoiceOver says about each country (its mastery).
    var countryStates: [UInt32: String]? = nil
    /// What VoiceOver says the map is for.
    var accessibilityHintText = "Drag to move, pinch to zoom, tap a country to learn about it."

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlOn

    /// Baseline for the gesture in progress.
    @State private var gesture: GestureBaseline?
    /// The last `fit` applied, so coming back to the map (from a page
    /// opened on it) keeps where the player had moved it.
    @State private var fitted: MapFit?
    /// Where the kid was looking, and on what size of screen, before the map
    /// moved to show a mistake. Nil: it hasn't moved.
    @State private var before: Before?
    /// True only while a pan/pinch is in progress. `@GestureState` resets on
    /// both end *and* cancellation (Control Center, a notification), which
    /// clears the baseline so the next gesture can never jump.
    @GestureState private var gestureActive = false

    /// Dragging has turned the world, and the finger is still down.
    private var isSpinning: Bool {
        gesture.map { $0.camera.meridian != camera.meridian } ?? false
    }

    private struct Before {
        let camera: MapCamera
        let layout: MapLayout
    }

    /// Where the map has been asked to look.
    private struct Aim: Equatable {
        let fit: MapFit?
        let mistake: MapMistake?
    }

    /// What a mistake has to fit in: it's shown afresh when the card grows
    /// for its verdict, and when the iPad turns.
    private struct MistakeSpace: Equatable {
        let mistake: MapMistake?
        let insets: MapInsets
        let size: CGSize
    }

    private struct GestureBaseline {
        var camera: MapCamera
        /// Drag translation already folded into `camera` (rebased when a
        /// pinch turns into a one-finger drag).
        var translation: CGSize = .zero
        var pinching = false
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // Built once per body pass, and only when something is reading
            // the map: sighted kids pay nothing. (A zoom glide changes the
            // camera once and the canvas animates itself, so this isn't
            // rebuilt per frame.)
            let elements = accessibilityElements(size)
            let canvas = MapCanvas(atlas: atlas, camera: camera, selection: selection,
                                   layout: MapLayout(atlas: atlas, size: size, insets: insets),
                                   labelMode: labelMode,
                                   covered: insets.avoid + [Self.controlsRect(in: size)],
                                   chosen: chosen, showsCountryNames: showsCountryNames,
                                   namedCountries: namedCountries, marks: marks, mistake: mistake,
                                   quizHighlight: quizHighlight,
                                   isSpinning: isSpinning, restingMeridian: camera.meridian)
            // Map labels are already big; past this they mostly collide
            // and vanish, so they stop growing (the card keeps growing).
            let touchable = interactive(canvas.dynamicTypeSize(...MapCanvas.largestType), size: size)
            readable(touchable, size: size, elements: elements)
                .overlay { countryElements(elements, size: size) }
                .overlay(alignment: .bottomLeading) { controls(size: size) }
        }
        .background(MapCanvas.space)
    }

    /// Pan, pinch, tap, and following the quiz's `fit` and the view's size.
    private func interactive(_ canvas: some View, size: CGSize) -> some View {
        canvas
            .contentShape(.rect)
            .gesture(panAndZoom(size: size))
            .onChange(of: gestureActive) { _, active in
                if !active { gesture = nil }
            }
            .onTapGesture(coordinateSpace: .local) { location in
                select(at: location, size: size)
            }
            .onChange(of: size) { oldSize, newSize in
                // Showing a mistake: that's fitted again below.
                guard before == nil else { return }
                camera = layout(newSize).carried(camera, from: layout(oldSize), fit: fit)
            }
            .onAppear {
                if let fit {
                    guard fit != fitted else { return }
                    fitted = fit
                    camera = layout(size).camera(for: fit, from: camera)
                } else if camera == MapCamera() {
                    // Never moved yet: start at the home view.
                    camera = layout(size).home()
                }
            }
            .onChange(of: Aim(fit: fit, mistake: mistake)) { old, new in
                if let fit = new.fit, fit != old.fit {
                    fitted = fit
                    before = nil
                    glide(to: layout(size).camera(for: fit, from: camera))
                } else if new.mistake == nil, let before {
                    self.before = nil
                    glide(to: layout(size).carried(before.camera, from: before.layout, fit: new.fit))
                }
            }
            .task(id: MistakeSpace(mistake: mistake, insets: insets, size: size)) {
                guard let mistake else { return }
                // The card is still growing: wait for it to settle.
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                show(mistake, size: size)
            }
    }

    /// Moves the map to show both countries of a mistake, always reckoned
    /// from where the kid was, so doing it again can't drift.
    private func show(_ mistake: MapMistake, size: CGSize) {
        let kids = before ?? Before(camera: camera, layout: layout(size))
        let from = layout(size).carried(kids.camera, from: kids.layout, fit: fit)
        let name = MapCanvas.nameRoom(atlas.countries[Int(mistake.picked)].name, typeSize: typeSize)
        if let both = layout(size).camera(showing: mistake, from: from, name: name) {
            before = kids
            glide(to: both)
        } else if before != nil {
            before = nil
            glide(to: from)
        }
    }

    /// A longer move than the buttons' (`move`): to somewhere else on the
    /// map, turning the world the short way round.
    private func glide(to goal: MapCamera) {
        let next = goal.turnedShortWay(from: camera)
        guard next != camera else { return }
        if reduceMotion {
            camera = next
        } else {
            withAnimation(.easeInOut(duration: 0.6)) { camera = next }
        }
    }

    /// What VoiceOver says the map is, and what it can do without gestures.
    private func readable(_ map: some View, size: CGSize, elements: [MapElement]) -> some View {
        let value = MapAccessibility.value(camera: camera, listedCount: listsCountries ? elements.count : nil)
        return map
            .accessibilityElement()
            .accessibilityLabel(MapAccessibility.label(rules: accessibilityRules))
            .accessibilityValue(value)
            .accessibilityHint(accessibilityHintText)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: zoom(by: 2, size: size)
                case .decrement: zoom(by: 0.5, size: size)
                @unknown default: break
                }
            }
            .accessibilityAction(named: Self.homeLabel) { goHome(size: size) }
            .accessibilityAction(named: "Look left") { look(by: CGSize(width: size.width / 3, height: 0), size: size) }
            .accessibilityAction(named: "Look right") { look(by: CGSize(width: -size.width / 3, height: 0), size: size) }
            .accessibilityAction(named: "Look up") { look(by: CGSize(width: 0, height: size.height / 3), size: size) }
            .accessibilityAction(named: "Look down") { look(by: CGSize(width: 0, height: -size.height / 3), size: size) }
    }

    /// Where the zoom buttons sit (bottom left), so labels avoid them.
    nonisolated static func controlsRect(in size: CGSize) -> CGRect {
        // 56 pt buttons, 12 pt apart, 20 pt padding (+12 pt more below).
        let button: CGFloat = 56
        let width: CGFloat = button + 40
        let height: CGFloat = button * 4 + 36 + 52
        return CGRect(x: 0, y: size.height - height, width: width, height: height)
    }

    /// Big zoom buttons (pinching is hard for small hands) and a "whole
    /// world" button so a kid lost in the ocean can always get back. It goes
    /// to the home view: in portrait the world fills the height, and zooming
    /// out shows every last bit of it.
    private func controls(size: CGSize) -> some View {
        VStack(spacing: 12) {
            mapButton("plus.magnifyingglass", label: "Zoom in") { zoom(by: 2, size: size) }
            mapButton("minus.magnifyingglass", label: "Zoom out") { zoom(by: 0.5, size: size) }
            sidesMenu(size: size)
            mapButton("house.fill", label: Self.homeLabel) { goHome(size: size) }
        }
        .padding(20)
        .padding(.bottom, 12)
    }

    /// Turns the world to one side of it: "The Americas", "Asia"…
    private func sidesMenu(size: CGSize) -> some View {
        Menu {
            ForEach(WorldSide.all, id: \.self) { side in
                Button(side.title, systemImage: side.symbol) { show(side, size: size) }
            }
        } label: {
            mapButtonFace("globe")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel(Self.sidesLabel)
    }

    // MARK: Without gestures (VoiceOver, Switch Control)

    private var accessibilityRules: MapAccessibilityRules {
        var rules = MapAccessibilityRules(marks: marks, quizTargets: quizTargets, quizOrder: quizOrder,
                                          namedCountries: namedCountries, chosen: chosen, selected: selection?.id,
                                          picked: mistake?.picked)
        if let countryStates {
            rules.mode = .stats
            rules.states = countryStates
        } else if case .quiz = labelMode {
            rules.mode = .quiz
        } else if onPick != nil {
            rules.mode = .picking
        }
        return rules
    }

    /// Whether anything is reading the map (VoiceOver, Switch Control; the
    /// UI tests stand in for them).
    private var listsCountries: Bool {
        #if DEBUG
        if CommandLine.arguments.contains(UITestLaunch.voiceOverFlag) { return true }
        #endif
        return voiceOverOn || switchControlOn
    }

    private func accessibilityElements(_ size: CGSize) -> [MapElement] {
        guard listsCountries else { return [] }
        return MapAccessibility.elements(atlas: shownAtlas, layout: layout(size), camera: camera,
                                         rules: accessibilityRules)
    }

    /// An invisible element over each country on screen: touch exploration
    /// reads the country under the finger, swiping steps through them.
    /// Activating one does what a tap on it does.
    private func countryElements(_ elements: [MapElement], size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(elements) { element in
                Color.clear
                    .frame(width: element.frame.width, height: element.frame.height)
                    .offset(x: element.frame.minX, y: element.frame.minY)
                    .accessibilityElement()
                    .accessibilityLabel(element.label)
                    .accessibilityValue(element.value)
                    .accessibilityAddTraits(element.isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { activate(element, size: size) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// The map as it's drawn now, turned to the camera's meridian.
    private var shownAtlas: Atlas {
        atlas.spun(to: camera.meridian, moving: isSpinning, zoom: camera.zoom)
    }

    private func activate(_ element: MapElement, size: CGSize) {
        guard atlas.countries.indices.contains(Int(element.id)) else { return }
        choose(atlas.countries[Int(element.id)], at: element.frame, size: size)
    }

    private func viewCenter(_ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: insets.top + (size.height - insets.top) / 2)
    }

    /// Moves the camera the way the zoom buttons do: a glide, or a jump
    /// with Reduce Motion.
    private func move(to next: MapCamera) {
        if reduceMotion {
            camera = next
        } else {
            withAnimation(.easeInOut(duration: 0.35)) { camera = next }
        }
    }

    private func zoom(by factor: CGFloat, size: CGSize) {
        move(to: layout(size).zoomed(camera, by: factor, around: viewCenter(size)))
    }

    /// The house button and its VoiceOver action: back to the home view
    /// (Rust's `camera_home`). In landscape that's the whole world; in
    /// portrait the world fills the height, so the name doesn't promise all
    /// of it.
    static let homeLabel = "Back to the start"

    private func goHome(size: CGSize) {
        move(to: layout(size).home(meridian: meridianTowards(from: camera.meridian, to: 0)))
    }

    static let sidesLabel = "Turn the world"

    /// The home view, turned the short way round to `side`.
    private func show(_ side: WorldSide, size: CGSize) {
        let meridian = meridianTowards(from: camera.meridian, to: meridianOfSide(side: side))
        move(to: layout(size).home(meridian: meridian))
    }

    /// Moves the map as a finger dragged by `translation` would.
    private func look(by translation: CGSize, size: CGSize) {
        move(to: layout(size).panned(camera, by: translation))
    }

    private func mapButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { mapButtonFace(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func mapButtonFace(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .frame(width: 56, height: 56)
            .background(.regularMaterial, in: .circle)
    }

    private func layout(_ size: CGSize) -> MapLayout {
        MapLayout(atlas: atlas, size: size, insets: insets)
    }

    // MARK: Gestures

    private func panAndZoom(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .simultaneously(with: MagnifyGesture(minimumScaleDelta: 0.01))
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { value in
                var base = gesture ?? GestureBaseline(camera: camera)
                let pinching = value.second != nil
                if base.pinching && !pinching {
                    // A finger lifted mid-pinch: continue as a drag from
                    // where the pinch left the map, without snapping back.
                    base = GestureBaseline(camera: camera,
                                           translation: value.first?.translation ?? .zero)
                } else if !base.pinching && pinching, let moved = value.first?.translation,
                          hypot(moved.width, moved.height) > Self.pinchSlack {
                    // A second finger joined a drag: a pinch never spins, so
                    // carry on from where the drag has turned the world to.
                    // (Less than this was the pinch's own start: undo it.)
                    base = GestureBaseline(camera: camera, translation: moved)
                }
                base.pinching = pinching
                gesture = base
                camera = nextCamera(from: base, value: value, size: size)
            }
            .onEnded { _ in gesture = nil }
    }

    /// How far a finger may slide, in points, before the other lands and
    /// still count as part of the pinch.
    private static let pinchSlack: CGFloat = 22

    private func nextCamera(
        from base: GestureBaseline,
        value: SimultaneousGesture<DragGesture, MagnifyGesture>.Value,
        size: CGSize
    ) -> MapCamera {
        let layout = layout(size)
        var next = base.camera
        if let magnify = value.second {
            next = layout.zoomed(base.camera, by: magnify.magnification, around: magnify.startLocation)
        }
        if let drag = value.first {
            next = layout.panned(next, by: CGSize(width: drag.translation.width - base.translation.width,
                                                 height: drag.translation.height - base.translation.height),
                                 spinning: value.second == nil)
        }
        // zoomed and panned already clamp; this covers a frame with neither.
        return value.first == nil && value.second == nil ? layout.clamped(next) : next
    }

    /// A quiz target whose main landmass is within a fingertip (22 pt) of
    /// the tap, nearest first. Without this, a tap on the ring drawn around
    /// a tiny target lands in the country around it.
    private func nearbyTarget(at location: CGPoint, layout: MapLayout) -> AtlasCountry? {
        guard !quizTargets.isEmpty else { return nil }
        let toScreen = layout.mapToScreen(camera)
        let targets = shownAtlas.countries.filter { quizTargets.contains($0.id) }.map {
            ScreenTarget(index: $0.id, bounds: MapRect($0.mainBounds.applying(toScreen)))
        }
        return nearbySmallTarget(targets: targets, x: Double(location.x), y: Double(location.y))
            .map { atlas.countries[Int($0)] }
    }

    private func select(at location: CGPoint, size: CGSize) {
        let layout = layout(size)
        let point = layout.mapPoint(at: location, camera: camera)
        // ~22 pt of fingertip slack, in map units.
        let hit = nearbyTarget(at: location, layout: layout)
            ?? atlas.country(at: point, meridian: camera.meridian, tolerance: 22 / layout.pointsPerUnit(camera))
        choose(hit, at: hit.map { cardBox(for: $0, tappedAt: location, layout: layout) }, size: size)
    }

    /// What the card should stay clear of. On a turned map a country can be
    /// cut in two by any edge, so it's the place tapped, not a box around
    /// both halves.
    private func cardBox(for country: AtlasCountry, tappedAt location: CGPoint, layout: MapLayout) -> CGRect {
        shownAtlas.meridian == 0
            ? country.bounds.applying(layout.mapToScreen(camera))
            : CGRect(origin: location, size: .zero)
    }

    /// What a tap on `hit` (nil: the sea) does. `box` is where it is on
    /// screen, so the card opens on the other side.
    private func choose(_ hit: AtlasCountry?, at box: CGRect?, size: CGSize) {
        if let box { cardOnLeadingSide = box.midX > size.width / 2 }
        if let onPick {
            if let hit { onPick(hit) }
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            // Tapping the selected country again keeps it; the sea clears it.
            selection = hit
        }
    }
}

/// The map's geometry for one view size. How far a kid may pan and zoom,
/// and fitting a region, are the Rust core's rules (`map::camera`); the
/// transforms for drawing and tapping are built from them here, so
/// gestures, taps and drawing agree.
struct MapLayout {
    let atlas: Atlas
    let size: CGSize
    let insets: MapInsets
    /// Area not covered by the floating top bar.
    private var visible: CGRect {
        CGRect(x: 0, y: insets.top, width: size.width, height: max(size.height - insets.top, 1))
    }

    var viewport: MapViewport {
        let w = atlas.bounds
        return MapViewport(width: Double(size.width), height: Double(size.height), topInset: Double(insets.top),
                           world: MapRect(w))
    }

    func pointsPerUnit(_ camera: MapCamera) -> CGFloat {
        CGFloat(cameraPointsPerUnit(view: viewport, camera: camera.state))
    }

    func mapToScreen(_ camera: MapCamera) -> CGAffineTransform {
        let k = pointsPerUnit(camera)
        return CGAffineTransform(translationX: visible.midX, y: visible.midY)
            .scaledBy(x: k, y: k)
            .translatedBy(x: -camera.center.x, y: -camera.center.y)
    }

    func mapPoint(at location: CGPoint, camera: MapCamera) -> CGPoint {
        location.applying(mapToScreen(camera).inverted())
    }

    /// Zooms by `factor`, keeping the map point under `anchor` fixed.
    func zoomed(_ camera: MapCamera, by factor: CGFloat, around anchor: CGPoint) -> MapCamera {
        MapCamera(cameraZoomed(view: viewport, camera: camera.state, factor: Double(factor),
                               anchorX: Double(anchor.x), anchorY: Double(anchor.y)),
                  meridian: camera.meridian)
    }

    /// Moves the map with a finger dragged by `translation` points: it pans,
    /// and where it can't pan further sideways it spins (`spin_panned`).
    /// Not `spinning` (the drift of a pinch): it only pans.
    func panned(_ camera: MapCamera, by translation: CGSize, spinning: Bool = true) -> MapCamera {
        guard spinning else {
            return MapCamera(cameraPanned(view: viewport, camera: camera.state,
                                          dx: Double(translation.width), dy: Double(translation.height)),
                             meridian: camera.meridian)
        }
        let next = spinPanned(view: viewport, camera: camera.state, meridian: camera.meridian,
                              dx: Double(translation.width), dy: Double(translation.height))
        return MapCamera(next.camera, meridian: next.meridian)
    }

    /// A camera that shows the whole of a map rectangle, with some margin.
    func camera(fitting rect: CGRect) -> MapCamera {
        MapCamera(cameraFitting(view: viewport, rect: MapRect(rect)))
    }

    /// Where `fit` asks to look, turning the short way round from `current`.
    func camera(for fit: MapFit, from current: MapCamera) -> MapCamera {
        var next = camera(fitting: fit.rect)
        next.meridian = meridianTowards(from: current.meridian, to: fit.meridian)
        return next
    }

    /// Where the map starts and the home button goes (the core's
    /// `camera_home`): the whole world in landscape; in portrait, zoomed in
    /// until the world fills the height.
    func home(meridian: Double = 0) -> MapCamera {
        MapCamera(cameraHome(view: viewport), meridian: meridian)
    }

    /// Where to look to show both countries of a mistake, clear of the card
    /// and the zoom buttons (the core's `view_of_mistake`). Nil: the picked
    /// one is already clearly on screen. `name` is the room its name needs.
    func camera(showing mistake: MapMistake, from camera: MapCamera, name: NameSize) -> MapCamera? {
        let covered = insets.avoid + [WorldMapView.controlsRect(in: size)]
        return atlas.world.viewOfMistake(view: viewport,
                                         from: SpunCamera(camera: camera.state, meridian: camera.meridian),
                                         covered: covered.map { MapRect($0) },
                                         asked: mistake.asked, picked: mistake.picked, name: name)
            .map { MapCamera($0.camera, meridian: $0.meridian) }
    }

    /// Where a country's name fits on what shows of its land (the core's
    /// `name_spot`). `room` includes the padding.
    func nameSpot(for country: UInt32, camera: MapCamera, room: CGSize, blocked: [CGRect]) -> CGPoint? {
        atlas.world.nameSpot(view: viewport, at: SpunCamera(camera: camera.state, meridian: camera.meridian),
                             covered: blocked.map { MapRect($0) }, country: country,
                             name: NameSize(width: Double(room.width), height: Double(room.height)))
            .map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    /// Where `camera`, on the `old` size of screen, looks on this one once
    /// the iPad has turned. At the home view it moves to this size's
    /// (portrait and landscape differ), whichever side of the world it shows;
    /// not moved since it was fitted, it fits this size too.
    func carried(_ camera: MapCamera, from old: MapLayout, fit: MapFit?) -> MapCamera {
        guard old.size != size else { return camera }
        if let fit, camera == old.camera(for: fit, from: camera) {
            return self.camera(for: fit, from: camera)
        }
        let atHome = camera == MapCamera() || camera == old.home(meridian: camera.meridian)
        return atHome ? home(meridian: camera.meridian) : clamped(camera)
    }

    /// Keeps the zoom in range and the world covering the view.
    func clamped(_ camera: MapCamera) -> MapCamera {
        MapCamera(cameraClamped(view: viewport, camera: camera.state), meridian: camera.meridian)
    }

    /// Map rectangle currently on screen (for culling).
    func visibleMapRect(_ camera: MapCamera) -> CGRect {
        CGRect(origin: .zero, size: size).applying(mapToScreen(camera).inverted())
    }
}

extension MapCamera {
    init(_ state: MapCameraState, meridian: Double = 0) {
        self.init(center: CGPoint(x: state.centerX, y: state.centerY), zoom: CGFloat(state.zoom), meridian: meridian)
    }

    /// The same view, reached from `current` by turning the world at most
    /// half way round (the same side of it can be any number of turns away).
    func turnedShortWay(from current: MapCamera) -> MapCamera {
        guard abs(meridian - current.meridian) > 180 else { return self }
        var next = self
        next.meridian = meridianTowards(from: current.meridian, to: meridian)
        return next
    }

    var state: MapCameraState {
        MapCameraState(centerX: Double(center.x), centerY: Double(center.y), zoom: Double(zoom))
    }
}

extension MapRect {
    init(_ rect: CGRect) {
        self.init(minX: Double(rect.minX), minY: Double(rect.minY), maxX: Double(rect.maxX), maxY: Double(rect.maxY))
    }
}

extension CGRect {
    init(_ rect: MapRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.maxX - rect.minX, height: rect.maxY - rect.minY)
    }
}

/// Draws the map. Its camera is animatable (center, log-zoom, meridian), so
/// `withAnimation` changes glide instead of jumping.
struct MapCanvas: View, Animatable {
    var atlas: Atlas
    var camera: MapCamera
    var selection: AtlasCountry?
    let layout: MapLayout
    var labelMode: MapLabelMode = .explore
    /// Screen rects with controls or the card on top: nothing is placed there.
    var covered: [CGRect] = []
    var chosen: Set<UInt32> = []
    var showsCountryNames = false
    var namedCountries: Set<UInt32>? = nil
    var marks: [UInt32: QuizMark] = [:]
    /// A wrong answer: its picked country is outlined, and both get a ring
    /// if they're small.
    var mistake: MapMistake?
    var quizHighlight = false
    /// A finger is turning the world.
    var isSpinning = false
    /// Where an animated turn ends (not animated itself): until the camera
    /// gets there, the world is turning.
    var restingMeridian: Double = 0

    typealias Middle = AnimatablePair<CGFloat, CGFloat>
    nonisolated var animatableData: AnimatablePair<Middle, AnimatablePair<CGFloat, Double>> {
        get {
            AnimatablePair(Middle(camera.center.x, camera.center.y),
                           AnimatablePair(log(camera.zoom), camera.meridian))
        }
        set {
            camera.center = CGPoint(x: newValue.first.first, y: newValue.first.second)
            camera.zoom = exp(newValue.second.first)
            camera.meridian = newValue.second.second
        }
    }

    // Political-atlas palette: muted land colors, one per Natural Earth
    // MAPCOLOR7 group so neighboring countries always differ.
    private static let land: [Color] = [
        Color(red: 0.94, green: 0.87, blue: 0.64), // sand
        Color(red: 0.78, green: 0.86, blue: 0.64), // sage
        Color(red: 0.94, green: 0.79, blue: 0.66), // apricot
        Color(red: 0.75, green: 0.85, blue: 0.78), // seafoam
        Color(red: 0.88, green: 0.80, blue: 0.88), // heather
        Color(red: 0.96, green: 0.84, blue: 0.68), // wheat
        Color(red: 0.85, green: 0.88, blue: 0.62), // olive
    ]
    private static let ocean = Color(red: 0.55, green: 0.75, blue: 0.89)
    static let space = Color(red: 0.11, green: 0.16, blue: 0.24)
    private static let border = Color(red: 0.30, green: 0.26, blue: 0.21)
    /// Selected country: much darker and redder than every land color, so
    /// it stands out by lightness too (not hue alone).
    private static let highlight = Color(red: 0.86, green: 0.30, blue: 0.20)
    private static let highlightEdge = Color(red: 0.35, green: 0.08, blue: 0.05)
    private static let todoEdge = Color(red: 0.05, green: 0.25, blue: 0.75)
    /// A wrong answer's country: a dark dashed edge, no result fill.
    private static let pickedEdge = Color(red: 0.20, green: 0.18, blue: 0.16)
    /// The country being asked about in a quiz: white with a heavy dark edge,
    /// unlike any result colour (`QuizResult.fill`) or the card's red.
    private static let quizHighlightFill = Color.white
    private static let quizHighlightEdge = Color(red: 0.08, green: 0.06, blue: 0.30)
    private static let chosenFill = Color(red: 0.16, green: 0.62, blue: 0.62)
    private static let chosenEdge = Color(red: 0.03, green: 0.30, blue: 0.32)

    var body: some View {
        Canvas { context, _ in turned().draw(in: &context) }
            // A wrapped label's lines are centred on its spot.
            .multilineTextAlignment(.center)
    }

    /// This canvas with its countries, features and labels slid round to
    /// the camera's meridian; as it is on the usual map.
    private func turned() -> MapCanvas {
        var canvas = self
        canvas.atlas = atlas.spun(to: camera.meridian, moving: isSpinning || camera.meridian != restingMeridian,
                                  zoom: camera.zoom)
        canvas.selection = selection.map { canvas.atlas.countries[Int($0.id)] }
        return canvas
    }

    private func draw(in context: inout GraphicsContext) {
        // One trip to the core per frame: the transform, and what's on screen.
        let toScreen = layout.mapToScreen(camera)
        let k = toScreen.a
        let visible = CGRect(origin: .zero, size: layout.size).applying(toScreen.inverted())
        let hairline = 1 / k
        var map = context
        map.concatenate(toScreen)

        map.fill(atlas.outline, with: .color(Self.ocean))
        // Turned, a country at the edge is drawn at both sides and cut off here.
        let unclipped = map
        if atlas.meridian != 0 { map.clip(to: atlas.outline) }
        map.stroke(atlas.graticule, with: .color(.white.opacity(0.28)), lineWidth: 0.7 * hairline)

        let fine = camera.zoom >= MapCamera.fineDetailZoom
        let shown = atlas.countries.filter { $0.bounds.intersects(visible) }
        for country in shown {
            let color = Self.land[(Int(country.meta.colorGroup) - 1).clamped(to: 0...(Self.land.count - 1))]
            map.fill(fine ? country.fine : country.coarse, with: .color(color), style: FillStyle(eoFill: true))
        }
        let features = atlas.features.filter {
            $0.minZoom <= camera.zoom && $0.bounds.intersects(visible)
        }
        drawPhysical(features, in: &map, hairline: hairline)
        for country in shown {
            map.stroke(fine ? country.fine : country.coarse,
                       with: .color(Self.border.opacity(0.8)), lineWidth: 0.7 * hairline)
        }
        // Quiz targets: finished ones are filled by result (QuizResult);
        // ones still to do get a bold blue border on top.
        for country in shown {
            let path = fine ? country.fine : country.coarse
            switch marks[country.id] {
            case .done(let result):
                map.fill(path, with: .color(result.fill), style: FillStyle(eoFill: true))
                map.stroke(path, with: .color(Self.border), lineWidth: 1.2 * hairline)
            case .mastery(let mastery):
                map.fill(path, with: .color(mastery.fill), style: FillStyle(eoFill: true))
                // Thinner on a country so small its outline would hide the fill.
                let tiny = max(country.ringBounds.width, country.ringBounds.height) < 24 * hairline
                map.stroke(path, with: .color(.white), lineWidth: (tiny ? 0.4 : 1.2) * hairline)
            case .todo, nil:
                break
            }
        }
        for country in shown where marks[country.id] == .todo && country.id != mistake?.picked {
            let path = fine ? country.fine : country.coarse
            map.fill(path, with: .color(.white.opacity(0.22)), style: FillStyle(eoFill: true))
            map.stroke(path, with: .color(Self.todoEdge),
                       style: StrokeStyle(lineWidth: 3 * hairline, lineJoin: .round))
            // Tiny targets (islands, city states) get a ring to aim at.
            let box = country.ringBounds.applying(toScreen)
            if max(box.width, box.height) < 18 {
                let ring = CGRect(x: box.midX - 17, y: box.midY - 17, width: 34, height: 34)
                context.stroke(Path(ellipseIn: ring), with: .color(.white), lineWidth: 5)
                context.stroke(Path(ellipseIn: ring), with: .color(Self.todoEdge), lineWidth: 3)
            }
        }
        // The country a wrong answer picked, even one that's in the quiz too.
        if let picked = shown.first(where: { $0.id == mistake?.picked }) {
            map.stroke(fine ? picked.fine : picked.coarse, with: .color(Self.pickedEdge),
                       style: StrokeStyle(lineWidth: 2.5 * hairline, dash: [6 * hairline, 4 * hairline]))
            // Small: the same edge, as a ring around it.
            if let around = Self.mistakeRing(picked.ringBounds.applying(toScreen)) {
                let ring = Path(ellipseIn: around)
                context.stroke(ring, with: .color(.white), lineWidth: 5)
                context.stroke(ring, with: .color(Self.pickedEdge), style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
            }
        }
        // Countries chosen for a quiz: a teal tint with a strong edge (not
        // the red of a selection, which means "the card is about this").
        for country in shown where chosen.contains(country.id) {
            let path = fine ? country.fine : country.coarse
            map.fill(path, with: .color(Self.chosenFill), style: FillStyle(eoFill: true))
            map.stroke(path, with: .color(Self.chosenEdge), lineWidth: 2 * hairline)
            let box = country.ringBounds.applying(toScreen)
            if max(box.width, box.height) < 14 {
                let ring = CGRect(x: box.midX - 16, y: box.midY - 16, width: 32, height: 32)
                context.stroke(Path(ellipseIn: ring), with: .color(Self.chosenEdge), lineWidth: 3)
            }
        }
        if let selection, selection.bounds.intersects(visible) {
            let path = fine ? selection.fine : selection.coarse
            map.fill(path, with: .color(quizHighlight ? Self.quizHighlightFill : Self.highlight),
                     style: FillStyle(eoFill: true))
            map.stroke(path, with: .color(quizHighlight ? Self.quizHighlightEdge : Self.highlightEdge),
                       style: StrokeStyle(lineWidth: (quizHighlight ? 5 : 3) * hairline, lineJoin: .round))
            // Tiny countries (a few points across): add a ring so the
            // selection is visible at all. Beside a wrong pick it gets one as
            // soon as that would, so the wrong one isn't easier to find.
            let box = selection.ringBounds.applying(toScreen)
            let tiny = max(box.width, box.height) < 14
            let small = CGRect(x: box.midX - 18, y: box.midY - 18, width: 36, height: 36)
            if let ring = mistake == nil ? (tiny ? small : nil) : Self.mistakeRing(box) {
                context.stroke(Path(ellipseIn: ring),
                               with: .color(quizHighlight ? Self.quizHighlightEdge : Self.highlightEdge), lineWidth: 3)
                context.stroke(Path(ellipseIn: ring.insetBy(dx: 3, dy: 3)), with: .color(.white), lineWidth: 2)
            }
        }
        unclipped.stroke(atlas.outline, with: .color(.white.opacity(0.5)), lineWidth: 1.5 * hairline)
        drawMarkersAndLabels(features, in: &context, visible: visible)
    }

    // MARK: A wrong answer

    /// The ring around a country of a wrong answer, if it's small on screen:
    /// its name goes under the ring, as it would cover the country itself.
    nonisolated static func mistakeRing(_ box: CGRect) -> CGRect? {
        let longest = max(box.width, box.height)
        guard longest < 36 else { return nil }
        let side = max(34, longest + 14)
        return CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
    }

    /// Map labels stop growing here: past it they mostly collide and vanish.
    static let largestType = DynamicTypeSize.xxxLarge

    /// Clear space around a label.
    nonisolated static let labelPadding: CGFloat = 4

    /// Around the name of a wrong answer's country: a little more, so that
    /// rounding can't put it a hair over the edge.
    nonisolated static let nameMargin = labelPadding + 1

    /// A label wider than this goes on a second line, so a very long name
    /// still fits beside the card at the largest map text. Labels are
    /// measured and drawn with the same width, so what's checked is what shows.
    nonisolated static let labelWrapWidth: CGFloat = 280
    nonisolated static let labelWrapSize = CGSize(width: labelWrapWidth, height: 1000)

    /// The room a country's name takes on one line, for the camera's framing
    /// of a wrong answer. On purpose more than a wrapped long name needs: the
    /// map then moves to show both countries rather than stay put.
    static func nameRoom(_ name: String, typeSize: DynamicTypeSize) -> NameSize {
        let category = UIContentSizeCategory(min(typeSize, largestType))
        let plain = UIFont.preferredFont(forTextStyle: .subheadline,
                                         compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        let font = UIFont.systemFont(ofSize: plain.pointSize, weight: .semibold)
        let size = (name as NSString).size(withAttributes: [.font: font])
        return NameSize(width: Double(size.width + 2 * nameMargin), height: Double(size.height + 2 * nameMargin))
    }

    /// Where the name of a wrong answer's country goes, so that it's always
    /// there to read. `room` includes the padding. With a `ring`: under it or
    /// over it, slid sideways if it wouldn't fit. Without: its usual place,
    /// else `onLand` (the core's `name_spot`), else slid too.
    nonisolated static func mistakeNameSpot(room: CGSize, label: CGPoint, ring: CGRect?, screen: CGRect,
                                            blocked: [CGRect], onLand: () -> CGPoint?) -> CGPoint? {
        let slid = { (at: CGPoint) in slide(room: room, at: at, screen: screen, blocked: blocked) }
        if let ring {
            return slid(CGPoint(x: ring.midX, y: ring.maxY + room.height / 2 + 1))
                ?? slid(CGPoint(x: ring.midX, y: ring.minY - room.height / 2 - 1))
        }
        let near = slid(label)
        return near == label ? near : onLand() ?? near
    }

    /// The nearest place left or right of `at` where `room` is on screen with
    /// nothing in the way, still over or under `at`.
    nonisolated private static func slide(room: CGSize, at: CGPoint, screen: CGRect, blocked: [CGRect]) -> CGPoint? {
        let half = room.width / 2
        var places = [at.x, screen.minX + half, screen.maxX - half]
        for rect in blocked { places += [rect.minX - half, rect.maxX + half] }
        let free = places.filter { x in
            let rect = CGRect(x: x - half, y: at.y - room.height / 2, width: room.width, height: room.height)
            return abs(x - at.x) <= half && screen.contains(rect) && !blocked.contains { $0.intersects(rect) }
        }
        return free.min { abs($0 - at.x) < abs($1 - at.x) }.map { CGPoint(x: $0, y: at.y) }
    }

    // MARK: Physical features

    private static let water = Color(red: 0.55, green: 0.75, blue: 0.89)
    private static let river = Color(red: 0.27, green: 0.53, blue: 0.80)
    private static let sand = Color(red: 0.93, green: 0.80, blue: 0.50)
    private static let waterText = Color(red: 0.10, green: 0.30, blue: 0.58)
    private static let landText = Color(red: 0.42, green: 0.27, blue: 0.12)

    /// Quiz mode: zoom from which landmarks appear on guessed countries. (A
    /// pin is only drawn when its name fits too, so there are never mystery
    /// dots.) Explore mode pins the selected country's landmarks at any zoom.
    static let landmarkZoom: CGFloat = 4

    /// Deserts (sandy wash), lakes, then rivers, in map space under borders.
    private func drawPhysical(_ features: [MapFeature], in map: inout GraphicsContext, hairline: CGFloat) {
        for f in features where f.kind == .desert {
            map.fill(f.path, with: .color(Self.sand.opacity(0.45)), style: FillStyle(eoFill: true))
        }
        for f in features where f.kind == .lake {
            map.fill(f.path, with: .color(Self.water), style: FillStyle(eoFill: true))
            map.stroke(f.path, with: .color(Self.river.opacity(0.6)), lineWidth: 0.6 * hairline)
        }
        // Rivers get a little thicker as you zoom in, but stay hairline-ish.
        let riverWidth = (0.8 + 0.25 * log2(camera.zoom)).clamped(to: 0.8...2.2) * hairline
        let style = StrokeStyle(lineWidth: riverWidth, lineCap: .round, lineJoin: .round)
        let visible = layout.visibleMapRect(camera)
        for f in features where f.kind == .river {
            for piece in f.pieces where piece.bounds.intersects(visible) {
                map.stroke(piece.path, with: .color(Self.river), style: style)
            }
        }
    }

    /// Capital star, peaks, landmark pins and labels, in screen space so they
    /// stay the same size at any zoom. Labels are placed in priority order
    /// (last frame's labels first, so they don't flicker while panning) and
    /// skipped if they would overlap one already placed, the top bar, the
    /// zoom buttons or the card. Map labels use smaller type than the rest
    /// of the kid UI so the map stays readable.
    private func drawMarkersAndLabels(_ features: [MapFeature], in context: inout GraphicsContext,
                                      visible: CGRect) {
        let toScreen = layout.mapToScreen(camera)
        // Open area: below the floating top bar.
        let screen = CGRect(x: 0, y: layout.insets.top, width: layout.size.width,
                            height: max(layout.size.height - layout.insets.top, 0))
        // Anchors farther out than this can't have an on-screen label.
        let reach = screen.insetBy(dx: -160, dy: -60)
        var placed: [CGRect] = covered
        var named: Set<String> = []
        var labels: [(text: GraphicsContext.ResolvedText, size: CGSize, at: CGPoint, angle: Angle)] = []
        var pinDots: [CGRect] = []
        var starBoxes: [CGRect] = []
        let memory = atlas.labelMemory
        var placedKeys: Set<String> = []

        func free(_ rect: CGRect) -> Bool {
            screen.contains(rect) && !placed.contains { $0.intersects(rect) }
        }

        // Capital star(s) of the selected country, first so nothing covers
        // them. In a quiz the star would answer "what's the capital?", so it
        // follows the same reveal rule as names.
        if let selection, labelMode.shows(NameReveal(owner: selection.id)) {
            for capital in selection.capitals {
                let p = capital.applying(toScreen)
                let box = CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)
                guard screen.contains(box) else { continue }
                MapSymbol.drawCapitalStar(in: &context, at: p, radius: 11)
                placed.append(box)
                starBoxes.append(box)
            }
        }

        func place(_ text: Text, at point: CGPoint, angle: Angle = .zero, padding: CGFloat = Self.labelPadding) -> Bool {
            let resolved = context.resolve(text)
            let size = resolved.measure(in: Self.labelWrapSize)
            let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                              width: size.width, height: size.height)
            // Rotated text: test against its axis-aligned bounds.
            let bounds = rect.applying(CGAffineTransform(translationX: point.x, y: point.y)
                .rotated(by: angle.radians).translatedBy(x: -point.x, y: -point.y))
                .insetBy(dx: -padding, dy: -padding)
            guard free(bounds) else { return false }
            placed.append(bounds)
            labels.append((resolved, size, point, angle))
            return true
        }

        // Country names (parents' map only), before every other label: the
        // country is what they're choosing. Biggest countries win space,
        // after those of a wrong answer: the picked one's name is the point.
        if showsCountryNames || namedCountries != nil {
            let toScreenRect = { (c: AtlasCountry) in c.ringBounds.applying(toScreen) }
            let named = atlas.countriesByArea
                .filter { $0.bounds.intersects(visible) && countryNameShown($0.id, showsAll: showsCountryNames, named: namedCountries) }
            let pair = [mistake?.picked, mistake?.asked].compactMap { id in named.first { $0.id == id } }
            let rings = [mistake?.picked, mistake?.asked].compactMap { $0 }
                .compactMap { Self.mistakeRing(toScreenRect(atlas.countries[Int($0)])) }
            let others = named.filter { country in !pair.contains { $0.id == country.id } }
            for country in pair + others {
                let box = toScreenRect(country)
                let inMistake = country.id == mistake?.picked || country.id == mistake?.asked
                // Too small to label at this zoom (tiny islands): skip.
                guard inMistake || max(box.width, box.height) > 18 else { continue }
                var at = CGPoint(x: CGFloat(country.meta.labelX), y: CGFloat(country.meta.labelY)).applying(toScreen)
                let isChosen = chosen.contains(country.id)
                let text = Text(country.name)
                    .font(.subheadline.weight(isChosen ? .heavy : .semibold))
                    // Solid black where the stats fill the country darker.
                    .foregroundStyle(isChosen ? Self.chosenEdge : .black.opacity(marks[country.id]?.isMastery == true ? 1 : 0.75))
                if inMistake {
                    let size = context.resolve(text).measure(in: Self.labelWrapSize)
                    let room = CGSize(width: size.width + 2 * Self.nameMargin, height: size.height + 2 * Self.nameMargin)
                    // Clear of both rings if it can be.
                    let spots = [placed + rings, placed].lazy.compactMap { blocked in
                        Self.mistakeNameSpot(room: room, label: at, ring: Self.mistakeRing(box), screen: screen,
                                             blocked: blocked) {
                            layout.nameSpot(for: country.id, camera: camera, room: room, blocked: blocked)
                        }
                    }
                    guard let spot = spots.first else { continue }
                    at = spot
                }
                _ = place(text, at: at)
            }
        }

        // Quiz: a badge on each finished target, so results don't rely on
        // colour alone. Parent stats can mark the whole world at once: there
        // the biggest countries go first, and a badge that would cover
        // another waits until the map is zoomed in (the list has them all).
        var badges: [CGRect] = []
        for country in atlas.countriesByArea {
            guard let mark = marks[country.id], let badge = mark.badge else { continue }
            let p = CGPoint(x: CGFloat(country.meta.labelX), y: CGFloat(country.meta.labelY)).applying(toScreen)
            let box = CGRect(x: p.x - 11, y: p.y - 30, width: 22, height: 22)
            guard screen.contains(box) else { continue }
            if mark.isMastery, badges.contains(where: { $0.intersects(box) }) { continue }
            badges.append(box)
            var glyph = context.resolve(Image(systemName: badge.symbol))
            glyph.shading = .color(badge.color)
            var layer = context
            layer.addFilter(.shadow(color: badge.halo, radius: 2))
            layer.draw(glyph, in: box)
            placed.append(box)
        }

        // Peak triangles: on screen and clear of what's there, or not at all
        // (a peak's name is only drawn with its triangle).
        var peaksDrawn = Set<Int>()
        for f in features where f.kind == .peak {
            let p = f.label.applying(toScreen)
            let box = CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)
            guard free(box) else { continue }
            var tri = Path()
            tri.move(to: CGPoint(x: p.x, y: p.y - 7))
            tri.addLine(to: CGPoint(x: p.x + 7, y: p.y + 5))
            tri.addLine(to: CGPoint(x: p.x - 7, y: p.y + 5))
            tri.closeSubpath()
            context.fill(tri, with: .color(Self.landText))
            placed.append(box)
            peaksDrawn.insert(f.index)
        }

        // Candidates in priority order, with last frame's labels moved to
        // the front of their group.
        func steady<T>(_ items: [T], key: (T) -> String) -> [T] {
            let (kept, rest) = items.reduce(into: ([T](), [T]())) { acc, item in
                if memory.placed.contains(key(item)) { acc.0.append(item) } else { acc.1.append(item) }
            }
            return kept + rest
        }
        let labelled = features.filter {
            !$0.name.isEmpty && $0.labelMinZoom <= camera.zoom && labelMode.shows($0.reveal)
                && reach.contains($0.label.applying(toScreen))
                && ($0.kind != .peak || peaksDrawn.contains($0.index))
        }
        let areas = steady(labelled.filter { $0.kind.labelPriority <= 1 }) { "f\($0.index)" }
        let others = steady(labelled.filter { $0.kind.labelPriority > 1 }) { "f\($0.index)" }
        // Landmarks. Exploring: only the selected country's, like its
        // capital star, so the map isn't cluttered with pins. In a quiz:
        // those of countries already guessed, as a reward, once zoomed in.
        let pins: [LandmarkPin]
        switch labelMode {
        case .explore:
            pins = selection?.landmarks ?? []
        case .quiz:
            pins = camera.zoom >= Self.landmarkZoom
                ? steady(atlas.landmarks.filter {
                    visible.contains($0.point) && labelMode.shows($0.reveal)
                }) { "l\($0.name)" }
                : []
        }

        // The selected country's landmarks come first (they're what the kid
        // asked about), then big areas, then water and peaks.
        for pin in pins {
            let at = pin.point.applying(toScreen)
            func dot(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14) }
            // A landmark in the capital (the Colosseum in Rome) would sit
            // under the star: its pin slides just beside the star instead,
            // on whichever side its name also fits.
            var spots = [at]
            if let star = starBoxes.first(where: { $0.intersects(dot(at)) }) {
                spots = [CGPoint(x: star.midX + 21, y: star.midY + 14),
                         CGPoint(x: star.midX - 21, y: star.midY + 14)]
            }
            let label = Text(pin.name).font(.subheadline.weight(.bold)).foregroundStyle(.black.opacity(0.8))
            for p in spots where free(dot(p)) && place(label, at: CGPoint(x: p.x, y: p.y + 18)) {
                placed.append(dot(p))
                pinDots.append(dot(p))
                placedKeys.insert("l\(pin.name)")
                break
            }
        }
        for f in areas where !named.contains(f.name) {
            if placeFeatureLabel(f) { named.insert(f.name) }
        }
        for f in others where !named.contains(f.name) {
            if placeFeatureLabel(f) { named.insert(f.name) }
        }
        memory.placed = placedKeys

        func placeFeatureLabel(_ f: MapFeature) -> Bool {
            let p = f.label.applying(toScreen)
            let text: Text
            var at = p
            switch f.kind {
            case .desert:
                text = Text(f.labelText).font(.headline.italic()).tracking(2)
                    .foregroundStyle(Self.landText.opacity(0.85))
            case .range:
                text = Text(f.labelText).font(.headline.italic().weight(.semibold))
                    .foregroundStyle(Self.landText)
            case .lake, .river:
                text = Text(f.labelText).font(.subheadline.italic())
                    .foregroundStyle(Self.waterText)
            case .peak:
                text = Text(f.labelText).font(.subheadline.weight(.semibold))
                    .foregroundStyle(Self.landText)
                at.y += 22
            }
            guard place(text, at: at, angle: f.kind == .river ? f.labelAngle : .zero) else { return false }
            placedKeys.insert("f\(f.index)")
            return true
        }

        // All labels in one layer with one soft white halo (two shadow
        // passes for the whole set, not per label).
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .white.opacity(0.95), radius: 1.5))
            layer.addFilter(.shadow(color: .white.opacity(0.8), radius: 3))
            for label in labels {
                var l = layer
                l.translateBy(x: label.at.x, y: label.at.y)
                l.rotate(by: label.angle)
                // In the box it was measured in, so it wraps the same way.
                l.draw(label.text, in: CGRect(x: -label.size.width / 2, y: -label.size.height / 2,
                                              width: label.size.width, height: label.size.height))
            }
        }
        for dot in pinDots {
            MapSymbol.drawLandmarkPin(in: &context, in: dot)
        }
    }
}

/// The map's two symbols, shared with the country card so its rows are a
/// legend: the same gold star means "capital", the same pin "famous place".
enum MapSymbol {
    static let starFill = Color(red: 1.0, green: 0.84, blue: 0.20)
    static let starEdge = Color(red: 0.35, green: 0.08, blue: 0.05)
    /// Deep violet: far from the red selection highlight and every land
    /// color, so pins stay visible on the selected country.
    static let pinFill = Color(red: 0.36, green: 0.18, blue: 0.62)
    static let pinEdge = Color(red: 0.12, green: 0.05, blue: 0.22)

    /// Five-pointed star, point up, centered on `center`.
    static func star(at center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        for i in 0..<10 {
            let r = i.isMultiple(of: 2) ? radius : radius * 0.45
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            let point = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    static func drawCapitalStar(in context: inout GraphicsContext, at center: CGPoint, radius: CGFloat) {
        let star = star(at: center, radius: radius)
        context.fill(star, with: .color(starFill))
        context.stroke(star, with: .color(starEdge),
                       style: StrokeStyle(lineWidth: max(1.5, radius / 5.5), lineJoin: .round))
    }

    static func drawLandmarkPin(in context: inout GraphicsContext, in rect: CGRect) {
        context.fill(Path(ellipseIn: rect), with: .color(pinEdge))
        context.fill(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.1, dy: rect.width * 0.1)),
                     with: .color(.white))
        context.fill(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.24, dy: rect.width * 0.24)),
                     with: .color(pinFill))
    }
}

/// The capital star as a view (card legend), drawn exactly like the map's.
struct CapitalStarIcon: View {
    var size: CGFloat = 28
    var body: some View {
        Canvas { context, canvasSize in
            MapSymbol.drawCapitalStar(in: &context,
                                      at: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2 + 1),
                                      radius: size / 2 - 1)
        }
        .frame(width: size, height: size)
    }
}

/// The landmark pin as a view (card legend), drawn exactly like the map's.
struct LandmarkPinIcon: View {
    var size: CGFloat = 22
    var body: some View {
        Canvas { context, canvasSize in
            MapSymbol.drawLandmarkPin(in: &context, in: CGRect(origin: .zero, size: canvasSize))
        }
        .frame(width: size, height: size)
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
