import AppKit
import SwiftUI

public struct MapCanvasView: View {
    @Bindable var store: StrataStore
    @State private var dragStartCamera: (x: Double, z: Double)?
    @State private var magnifyStartZoom: Double?

    public init(store: StrataStore) {
        self.store = store
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                if store.viewMode == .isometric25D {
                    MetalIsometricView(
                        chunkMeshes: store.voxelChunkMeshes,
                        cacheEpoch: store.voxelCacheEpoch,
                        meshRevision: store.voxelMeshRevision,
                        cameraX: store.cameraX,
                        cameraZ: store.cameraZ,
                        baseY: Double(min(64, store.sliceMaxY)),
                        zoom: store.zoom,
                        rotation: store.isoRotation,
                        dimension: store.selectedDimension
                    )
                }

                Canvas(opaque: store.viewMode == .topDown2D, rendersAsynchronously: false) { context, size in
                    drawMap(in: &context, size: size)
                }
                .onAppear {
                    store.updateViewportSize(geo.size)
                    store.recomputeNearestStructures(force: true)
                    store.scheduleBiomeRefresh()
                    if store.viewMode == .isometric25D {
                        store.scheduleVoxelMeshBuild()
                    }
                }
                .onChange(of: geo.size) { _, newSize in
                    store.updateViewportSize(newSize)
                }
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if dragStartCamera == nil {
                                dragStartCamera = (store.cameraX, store.cameraZ)
                                if store.isFollowing {
                                    store.isFollowing = false
                                }
                            }
                            if let start = dragStartCamera {
                                switch store.viewMode {
                                case .topDown2D:
                                    store.cameraX = start.x - value.translation.width / store.zoom
                                    store.cameraZ = start.z - value.translation.height / store.zoom
                                case .isometric25D:
                                    let proj = makeIsoProjection(size: geo.size)
                                    let (dx, dz) = proj.screenDeltaToWorld(
                                        dsx: -value.translation.width,
                                        dsy: -value.translation.height
                                    )
                                    store.cameraX = start.x + dx
                                    store.cameraZ = start.z + dz
                                    store.scheduleVoxelMeshBuild()
                                }
                            }
                        }
                        .onEnded { _ in
                            dragStartCamera = nil
                            store.panCameraEnded()
                        }
                )
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if magnifyStartZoom == nil {
                                magnifyStartZoom = store.zoom
                            }
                            if let base = magnifyStartZoom {
                                let targetZoom = min(16.0, max(0.15, base * value.magnification))
                                let factor = targetZoom / max(store.zoom, 0.001)
                                store.zoomBy(factor: factor, anchorScreenPoint: value.startLocation, in: geo.size)
                            }
                        }
                        .onEnded { _ in
                            magnifyStartZoom = nil
                            store.scheduleBiomeRefresh()
                            if store.viewMode == .isometric25D {
                                store.scheduleVoxelMeshBuild()
                            }
                        }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        switch store.viewMode {
                        case .topDown2D:
                            let wx = store.cameraX + (location.x - geo.size.width / 2.0) / store.zoom
                            let wz = store.cameraZ + (location.y - geo.size.height / 2.0) / store.zoom
                            store.hoveredBlock = (Int(floor(wx)), Int(floor(wz)))
                        case .isometric25D:
                            let proj = makeIsoProjection(size: geo.size)
                            let (dx, dz) = proj.screenDeltaToWorld(
                                dsx: location.x - geo.size.width * 0.5,
                                dsy: location.y - geo.size.height * 0.5
                            )
                            store.hoveredBlock = (Int(floor(store.cameraX + dx)), Int(floor(store.cameraZ + dz)))
                        }
                    case .ended:
                        store.hoveredBlock = nil
                    }
                }
                .background(
                    ScrollWheelCatcher { deltaY, cursorPoint in
                        let factor = deltaY > 0 ? 1.12 : (1.0 / 1.12)
                        store.zoomBy(factor: factor, anchorScreenPoint: cursorPoint, in: geo.size)
                    }
                )

                // Re-follow pill when user dragged away from selected player
                if let player = store.selectedPlayer, !store.isFollowing {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                store.recenterOnSelectedPlayer()
                            } label: {
                                Label(
                                    String(format: String(localized: "Re-follow %@"), player.name),
                                    systemImage: "location.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .padding(14)
                        }
                        Spacer()
                    }
                }

                // Bottom HUD & 2.5D controls
                VStack {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 12) {
                        hudPill
                        Spacer()
                        if store.viewMode == .isometric25D {
                            isometricControlsBar
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private var hudPill: some View {
        let displayX = store.hoveredBlock?.x ?? Int(store.cameraX.rounded())
        let displayZ = store.hoveredBlock?.z ?? Int(store.cameraZ.rounded())
        return HStack(spacing: 10) {
            Text("X: \(displayX)  Z: \(displayZ)")
                .monospacedDigit()
            Divider()
                .frame(height: 12)
            Text(String(format: "%.2fx", store.zoom))
                .monospacedDigit()
            if !store.regions.isEmpty {
                Divider()
                    .frame(height: 12)
                Text(String(format: String(localized: "%d chunks"), store.loadedChunkCount))
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: Capsule())
    }

    private var isometricControlsBar: some View {
        HStack(spacing: 12) {
            // 90-degree rotation controls
            HStack(spacing: 4) {
                Button {
                    store.rotateIsometricCounterClockwise()
                } label: {
                    Image(systemName: "rotate.left")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Rotate 90° Counter-Clockwise"))

                Text(store.isoRotation.shortLabel)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .frame(minWidth: 26)

                Button {
                    store.rotateIsometricClockwise()
                } label: {
                    Image(systemName: "rotate.right")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Rotate 90° Clockwise"))
            }

            Divider()
                .frame(height: 16)

            // Y-level height slice slider
            HStack(spacing: 8) {
                Image(systemName: "square.3.layers.3d.down.left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Y ≤ \(store.sliceMaxY)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(store.sliceMaxY) },
                        set: { store.sliceMaxY = Int($0.rounded()) }
                    ),
                    in: -64...320,
                    step: 1
                )
                .controlSize(.small)
                .frame(width: 140)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
    }

    private func makeIsoProjection(size: CGSize) -> IsometricProjection {
        IsometricProjection(
            cameraX: store.cameraX,
            cameraZ: store.cameraZ,
            baseY: Double(min(64, store.sliceMaxY)),
            zoom: store.zoom,
            rotation: store.isoRotation,
            viewportSize: size
        )
    }

    private func projectPoint(x: Double, y: Double, z: Double, size: CGSize) -> CGPoint {
        switch store.viewMode {
        case .topDown2D:
            return CGPoint(
                x: size.width * 0.5 + (x - store.cameraX) * store.zoom,
                y: size.height * 0.5 + (z - store.cameraZ) * store.zoom
            )
        case .isometric25D:
            return makeIsoProjection(size: size).project(x: x, y: y, z: z)
        }
    }

    private func drawMap(in context: inout GraphicsContext, size: CGSize) {
        let viewport = CGRect(origin: .zero, size: size)

        switch store.viewMode {
        case .topDown2D:
            drawTopDownTerrain(in: &context, size: size, viewport: viewport)
        case .isometric25D:
            // Terrain and water are rendered hardware-accelerated by MetalIsometricView underneath
            break
        }

        // Nearest structure dashed guides & pins
        drawStructureGuides(in: &context, size: size)

        // Online players
        for player in store.playersInCurrentDimension {
            drawPlayer(player, isSelected: player.id == store.selectedPlayerID, in: &context, size: size)
        }
    }

    private func drawTopDownTerrain(in context: inout GraphicsContext, size: CGSize, viewport: CGRect) {
        // 1. Base background
        let bgColor: Color = switch store.selectedDimension {
        case .overworld: Color(red: 0.08, green: 0.11, blue: 0.14)
        case .nether: Color(red: 0.16, green: 0.07, blue: 0.07)
        case .end: Color(red: 0.09, green: 0.07, blue: 0.14)
        }
        context.fill(Path(viewport), with: .color(bgColor))

        // 2. Predicted biome backdrop for unexplored areas (translucent)
        let biomeWorldSize = Double(store.biomeTileWorldSize)
        context.drawLayer { layer in
            layer.opacity = 0.42
            for (coord, tileImage) in store.biomeTiles {
                let worldX = Double(coord.rx) * biomeWorldSize
                let worldZ = Double(coord.rz) * biomeWorldSize
                let topLeft = projectPoint(x: worldX, y: 64, z: worldZ, size: size)
                let screenDim = biomeWorldSize * store.zoom
                let rect = CGRect(x: topLeft.x, y: topLeft.y, width: screenDim, height: screenDim)
                if !rect.intersects(viewport) { continue }
                layer.draw(Image(decorative: tileImage, scale: 1.0), in: rect)
            }
        }

        // 3. Explored Anvil / Pump regions (opaque)
        let regionWorldSize = Double(RegionSurface.size)
        for region in store.regions.values {
            let worldX = Double(region.coord.rx) * regionWorldSize
            let worldZ = Double(region.coord.rz) * regionWorldSize
            let topLeft = projectPoint(x: worldX, y: 64, z: worldZ, size: size)
            let screenDim = regionWorldSize * store.zoom
            let rect = CGRect(x: topLeft.x, y: topLeft.y, width: screenDim, height: screenDim)
            if !rect.intersects(viewport) { continue }
            context.draw(Image(decorative: region.image, scale: 1.0), in: rect)
        }

        // 4. Grid lines & origin crosshair
        drawGrid(in: &context, size: size)

        let origin = projectPoint(x: 0, y: 64, z: 0, size: size)
        if origin.x >= -20 && origin.x <= size.width + 20 && origin.y >= -20 && origin.y <= size.height + 20 {
            var cross = Path()
            cross.move(to: CGPoint(x: origin.x - 8, y: origin.y))
            cross.addLine(to: CGPoint(x: origin.x + 8, y: origin.y))
            cross.move(to: CGPoint(x: origin.x, y: origin.y - 8))
            cross.addLine(to: CGPoint(x: origin.x, y: origin.y + 8))
            context.stroke(cross, with: .color(.white.opacity(0.35)), lineWidth: 1)
        }
    }

    private func drawStructureGuides(in context: inout GraphicsContext, size: CGSize) {
        guard !store.nearestStructures.isEmpty else { return }

        let guideStart = store.guideOrigin
        let startY = store.selectedPlayer?.y ?? Double(min(64, store.sliceMaxY))
        let startPt = projectPoint(x: guideStart.x, y: startY, z: guideStart.z, size: size)
        let pinY = Double(min(72, store.sliceMaxY))

        for structure in store.nearestStructures {
            let endPt = projectPoint(x: Double(structure.x), y: pinY, z: Double(structure.z), size: size)
            let isHighlighted = structure.id == store.highlightedStructureID
            let color = structure.category.tintColor

            // Dashed guide line
            var line = Path()
            line.move(to: startPt)
            line.addLine(to: endPt)
            context.stroke(
                line,
                with: .color(color.opacity(isHighlighted ? 0.95 : 0.55)),
                style: StrokeStyle(
                    lineWidth: isHighlighted ? 2.5 : 1.4,
                    lineCap: .round,
                    dash: isHighlighted ? [8, 4] : [5, 5]
                )
            )

            guard endPt.x >= -80 && endPt.x <= size.width + 80 && endPt.y >= -80 && endPt.y <= size.height + 80 else {
                continue
            }

            if isHighlighted {
                let ring = Path(ellipseIn: CGRect(x: endPt.x - 18, y: endPt.y - 18, width: 36, height: 36))
                context.fill(ring, with: .color(color.opacity(0.22)))
                context.stroke(ring, with: .color(color), lineWidth: 2)
            }

            let pinRadius: CGFloat = isHighlighted ? 11 : 9
            let pinCircle = Path(ellipseIn: CGRect(
                x: endPt.x - pinRadius,
                y: endPt.y - pinRadius,
                width: pinRadius * 2,
                height: pinRadius * 2
            ))
            context.fill(pinCircle, with: .color(color))
            context.stroke(pinCircle, with: .color(.white.opacity(0.9)), lineWidth: 1.5)

            let symbol = context.resolve(
                Text(Image(systemName: structure.category.systemImage))
                    .font(.system(size: isHighlighted ? 10 : 8, weight: .bold))
                    .foregroundStyle(.white)
            )
            context.draw(symbol, at: endPt, anchor: .center)

            let labelText = Text("\(structure.category.localizedName) (\(Int(structure.distance.rounded()))m)")
                .font(.caption2.weight(isHighlighted ? .semibold : .medium))
                .foregroundStyle(.white)
            let resolved = context.resolve(labelText)
            let textSize = resolved.measure(in: CGSize(width: 240, height: 24))
            let pillRect = CGRect(
                x: endPt.x - textSize.width * 0.5 - 5,
                y: endPt.y + pinRadius + 3,
                width: textSize.width + 10,
                height: textSize.height + 3
            )
            context.fill(Path(roundedRect: pillRect, cornerRadius: 5), with: .color(.black.opacity(isHighlighted ? 0.82 : 0.62)))
            context.draw(resolved, at: CGPoint(x: endPt.x, y: pillRect.midY), anchor: .center)
        }
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let stepBlocks: Double
        if store.zoom >= 3.0 {
            stepBlocks = 16
        } else if store.zoom >= 0.7 {
            stepBlocks = 64
        } else {
            stepBlocks = 512
        }

        let minWorldX = store.cameraX - (size.width * 0.5) / store.zoom
        let maxWorldX = store.cameraX + (size.width * 0.5) / store.zoom
        let minWorldZ = store.cameraZ - (size.height * 0.5) / store.zoom
        let maxWorldZ = store.cameraZ + (size.height * 0.5) / store.zoom

        let startX = floor(minWorldX / stepBlocks) * stepBlocks
        let startZ = floor(minWorldZ / stepBlocks) * stepBlocks

        var gridPath = Path()
        var x = startX
        while x <= maxWorldX {
            let sx = size.width * 0.5 + (x - store.cameraX) * store.zoom
            gridPath.move(to: CGPoint(x: sx, y: 0))
            gridPath.addLine(to: CGPoint(x: sx, y: size.height))
            x += stepBlocks
        }
        var z = startZ
        while z <= maxWorldZ {
            let sy = size.height * 0.5 + (z - store.cameraZ) * store.zoom
            gridPath.move(to: CGPoint(x: 0, y: sy))
            gridPath.addLine(to: CGPoint(x: size.width, y: sy))
            z += stepBlocks
        }
        context.stroke(gridPath, with: .color(.white.opacity(0.12)), lineWidth: 1)
    }

    private func drawPlayer(
        _ player: PlayerState,
        isSelected: Bool,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        let pt = projectPoint(x: player.x, y: player.y, z: player.z, size: size)
        guard pt.x >= -60 && pt.x <= size.width + 60 && pt.y >= -60 && pt.y <= size.height + 60 else {
            return
        }

        // In 2.5D mode, draw vertical drop-line to ground reference plane to convey altitude
        if store.viewMode == .isometric25D {
            let groundY = Double(min(62, store.sliceMaxY))
            let groundPt = projectPoint(x: player.x, y: groundY, z: player.z, size: size)
            var dropLine = Path()
            dropLine.move(to: pt)
            dropLine.addLine(to: groundPt)
            context.stroke(
                dropLine,
                with: .color((isSelected ? Color.yellow : Color.white).opacity(0.75)),
                style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])
            )
            let shadow = Path(ellipseIn: CGRect(x: groundPt.x - 5, y: groundPt.y - 3, width: 10, height: 6))
            context.fill(shadow, with: .color(.black.opacity(0.55)))
        }

        if isSelected {
            let halo = Path(ellipseIn: CGRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32))
            context.fill(halo, with: .color(.accentColor.opacity(0.24)))
            context.stroke(halo, with: .color(.accentColor), lineWidth: 1.5)
        }

        // Facing arrow (transformed by isometric rotation in 2.5D)
        let rad = player.yaw * .pi / 180.0
        var dirX = -sin(rad)
        var dirY = cos(rad)
        if store.viewMode == .isometric25D {
            let (rx, rz) = store.isoRotation.rotate(dx: dirX, dz: dirY)
            let sx = rx - rz
            let sy = (rx + rz) * 0.5
            let len = max(0.001, hypot(sx, sy))
            dirX = sx / len
            dirY = sy / len
        }
        let perpX = -dirY
        let perpY = dirX

        let tip = CGPoint(x: pt.x + dirX * 12, y: pt.y + dirY * 12)
        let leftWing = CGPoint(x: pt.x - dirX * 7 + perpX * 6, y: pt.y - dirY * 7 + perpY * 6)
        let notch = CGPoint(x: pt.x - dirX * 3, y: pt.y - dirY * 3)
        let rightWing = CGPoint(x: pt.x - dirX * 7 - perpX * 6, y: pt.y - dirY * 7 - perpY * 6)

        var arrow = Path()
        arrow.move(to: tip)
        arrow.addLine(to: leftWing)
        arrow.addLine(to: notch)
        arrow.addLine(to: rightWing)
        arrow.closeSubpath()

        let fillColor: Color = isSelected ? .yellow : .white
        context.fill(arrow, with: .color(fillColor))
        context.stroke(arrow, with: .color(.black.opacity(0.75)), lineWidth: 1.2)

        let text = Text(player.name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
        let resolved = context.resolve(text)
        let textSize = resolved.measure(in: CGSize(width: 200, height: 30))
        let pillRect = CGRect(
            x: pt.x - textSize.width * 0.5 - 6,
            y: pt.y + 14,
            width: textSize.width + 12,
            height: textSize.height + 4
        )
        let pillPath = Path(roundedRect: pillRect, cornerRadius: 6)
        context.fill(pillPath, with: .color(.black.opacity(0.72)))
        context.draw(resolved, at: CGPoint(x: pt.x, y: pillRect.midY), anchor: .center)
    }
}

/// Captures mouse scroll-wheel / trackpad scroll gestures with cursor position (top-left origin) for anchored zooming.
private struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ScrollCaptureView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ScrollCaptureView)?.onScroll = onScroll
    }

    private final class ScrollCaptureView: NSView {
        var onScroll: ((CGFloat, CGPoint) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else {
                        return event
                    }
                    let location = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(location), abs(event.scrollingDeltaY) > 0.01 {
                        let swiftUIPoint = CGPoint(x: location.x, y: self.bounds.height - location.y)
                        self.onScroll?(event.scrollingDeltaY, swiftUIPoint)
                        return nil
                    }
                    return event
                }
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
