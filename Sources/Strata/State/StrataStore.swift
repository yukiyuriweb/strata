import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class StrataStore {
    public static let defaultFallbackWorldPath = "/Users/yuki/foundry/pumpkin-server/world"

    public var liveState: LiveState?
    public var liveStateLastUpdated: Date?
    public var liveStatePath: String = LiveState.defaultFilePath

    // Manual fallback overrides when plugin JSON is unavailable
    public var manualWorldPath: String = ""
    public var manualSeedText: String = ""
    public var useManualOverride: Bool = false

    public var worldMetadata: WorldMetadata?
    public var regions: [RegionCoord: RenderedRegion] = [:]
    public var biomeTiles: [RegionCoord: CGImage] = [:]
    public var isoImage: CGImage?

    public var viewMode: MapViewMode = .topDown2D {
        didSet {
            if oldValue != viewMode, viewMode == .isometric25D {
                scheduleIsometricRender()
            }
        }
    }

    public var isoRotation: IsometricRotation = .northEast {
        didSet {
            if oldValue != isoRotation, viewMode == .isometric25D {
                scheduleIsometricRender()
            }
        }
    }

    public var sliceMaxY: Int = 320 {
        didSet {
            if oldValue != sliceMaxY {
                scheduleSliceRefresh()
            }
        }
    }

    public var selectedDimension: Dimension = .overworld {
        didSet {
            if oldValue != selectedDimension {
                highlightedStructureID = nil
                biomeTiles = [:]
                recomputeNearestStructures()
                Task {
                    await refreshRegionsNow()
                    await refreshBiomeTilesIfNeeded()
                }
            }
        }
    }

    public var selectedPlayerID: String? {
        didSet {
            if let player = selectedPlayer {
                isFollowing = true
                if selectedDimension != player.dimension {
                    selectedDimension = player.dimension
                }
                cameraX = player.x
                cameraZ = player.z
            } else {
                isFollowing = false
            }
            recomputeNearestStructures()
            Task { await refreshBiomeTilesIfNeeded() }
        }
    }

    public var isFollowing: Bool = false
    public var cameraX: Double = 0
    public var cameraZ: Double = 0
    public var zoom: Double = 1.5 // points per block
    public var viewportSize: CGSize = CGSize(width: 800, height: 600)
    public var hoveredBlock: (x: Int, z: Int)?

    public var enabledStructures: Set<StructureCategory> = Set(StructureCategory.allCases)
    public var nearestStructures: [LocatedStructure] = []
    public var highlightedStructureID: String?

    public var showInspector: Bool = true
    public var showWorldSettingsSheet: Bool = false

    private let regionCache = RegionCache()
    private let biomeTileCache = BiomeTileCache()
    private var livePollTask: Task<Void, Never>?
    private var regionPollTask: Task<Void, Never>?
    private var biomeTask: Task<Void, Never>?
    private var isoRenderTask: Task<Void, Never>?
    private var sliceRefreshTask: Task<Void, Never>?
    private var lastLiveModDate: Date?
    private var lastLoadedWorldPath: String?
    private var lastStructureOrigin: (seed: Int64, dim: Dimension, x: Int, z: Int, mask: Set<StructureCategory>)?

    public init() {}

    public var effectiveWorldPath: String {
        if useManualOverride, !manualWorldPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return manualWorldPath.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let path = liveState?.worldPath, !path.isEmpty {
            return path
        }
        if FileManager.default.fileExists(atPath: Self.defaultFallbackWorldPath) {
            return Self.defaultFallbackWorldPath
        }
        return ""
    }

    public var effectiveSeed: Int64? {
        if useManualOverride, let parsed = Int64(manualSeedText.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        if let liveSeed = liveState?.seed {
            return liveSeed
        }
        return worldMetadata?.seed
    }

    public var onlinePlayers: [PlayerState] {
        liveState?.players ?? []
    }

    public var playersInCurrentDimension: [PlayerState] {
        onlinePlayers.filter { $0.dimension == selectedDimension }
    }

    public var selectedPlayer: PlayerState? {
        guard let id = selectedPlayerID else { return nil }
        return onlinePlayers.first { $0.id == id }
    }

    /// Reference point for nearest-structure search: selected player if in current dimension, otherwise camera center.
    public var guideOrigin: (x: Double, z: Double) {
        if let player = selectedPlayer, player.dimension == selectedDimension {
            return (player.x, player.z)
        }
        return (cameraX, cameraZ)
    }

    public var loadedChunkCount: Int {
        regions.values.reduce(0) { $0 + $1.chunkCount }
    }

    public func startMonitoring() {
        guard livePollTask == nil else { return }

        livePollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.pollLiveStateOnce()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }

        regionPollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshRegionsNow()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    public func stopMonitoring() {
        livePollTask?.cancel()
        livePollTask = nil
        regionPollTask?.cancel()
        regionPollTask = nil
        biomeTask?.cancel()
        biomeTask = nil
        isoRenderTask?.cancel()
        isoRenderTask = nil
        sliceRefreshTask?.cancel()
        sliceRefreshTask = nil
    }

    public func pollLiveStateOnce() {
        let url = URL(fileURLWithPath: liveStatePath)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            if liveState != nil {
                liveState = nil
                lastLiveModDate = nil
            }
            refreshWorldMetadataIfNeeded()
            recomputeNearestStructures()
            return
        }

        let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modDate, modDate == lastLiveModDate, liveState != nil {
            return
        }

        guard let decoded = try? LiveState.load(from: url) else {
            return
        }

        lastLiveModDate = modDate
        liveState = decoded
        liveStateLastUpdated = Date()

        refreshWorldMetadataIfNeeded()

        if let id = selectedPlayerID, !decoded.players.contains(where: { $0.id == id }) {
            selectedPlayerID = nil
            isFollowing = false
        }

        if isFollowing, let player = selectedPlayer {
            if selectedDimension != player.dimension {
                selectedDimension = player.dimension
            }
            cameraX = player.x
            cameraZ = player.z
        }

        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func refreshWorldMetadataIfNeeded() {
        let path = effectiveWorldPath
        guard !path.isEmpty else {
            worldMetadata = nil
            return
        }
        if path != lastLoadedWorldPath {
            lastLoadedWorldPath = path
            worldMetadata = WorldMetadata.load(from: URL(fileURLWithPath: path))
            recomputeNearestStructures()
            Task {
                await refreshRegionsNow()
                await refreshBiomeTilesIfNeeded()
            }
        }
    }

    public func refreshRegionsNow() async {
        let path = effectiveWorldPath
        guard !path.isEmpty else {
            regions = [:]
            return
        }
        let regionDir = WorldMetadata.regionDirectory(
            worldURL: URL(fileURLWithPath: path),
            dimension: selectedDimension
        )
        let updated = await regionCache.refresh(regionDirectory: regionDir, maxY: sliceMaxY)
        regions = updated
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func scheduleSliceRefresh() {
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
        sliceRefreshTask?.cancel()
        sliceRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await self?.refreshRegionsNow()
        }
    }

    public func scheduleIsometricRender() {
        guard viewMode == .isometric25D else { return }
        let input = IsometricRenderer.RenderInput(
            viewportSize: viewportSize,
            cameraX: cameraX,
            cameraZ: cameraZ,
            zoom: zoom,
            rotation: isoRotation,
            maxY: sliceMaxY,
            dimension: selectedDimension,
            seed: effectiveSeed,
            regions: regions
        )
        isoRenderTask?.cancel()
        isoRenderTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                IsometricRenderer.render(input: input)
            }.value
            guard !Task.isCancelled else { return }
            self?.isoImage = rendered
        }
    }

    public func rotateIsometricClockwise() {
        isoRotation = isoRotation.nextClockwise
    }

    public func rotateIsometricCounterClockwise() {
        isoRotation = isoRotation.nextCounterClockwise
    }

    public func updateViewportSize(_ size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        if abs(viewportSize.width - size.width) > 4 || abs(viewportSize.height - size.height) > 4 {
            viewportSize = size
            scheduleBiomeRefresh()
            if viewMode == .isometric25D {
                scheduleIsometricRender()
            }
        }
    }

    public func scheduleBiomeRefresh() {
        biomeTask?.cancel()
        biomeTask = Task { [weak self] in
            await self?.refreshBiomeTilesIfNeeded()
        }
    }

    public func refreshBiomeTilesIfNeeded() async {
        guard let seed = effectiveSeed else {
            biomeTiles = [:]
            return
        }

        let halfW = (viewportSize.width * 0.5) / max(zoom, 0.15)
        let halfH = (viewportSize.height * 0.5) / max(zoom, 0.15)
        let minRX = Int(floor((cameraX - halfW) / 512.0)) - 1
        let maxRX = Int(floor((cameraX + halfW) / 512.0)) + 1
        let minRZ = Int(floor((cameraZ - halfH) / 512.0)) - 1
        let maxRZ = Int(floor((cameraZ + halfH) / 512.0)) + 1

        // Cap visible tile count when zoomed very far out
        let spanX = maxRX - minRX + 1
        let spanZ = maxRZ - minRZ + 1
        guard spanX * spanZ <= 100 else { return }

        var coords: [RegionCoord] = []
        coords.reserveCapacity(spanX * spanZ)
        for rz in minRZ...maxRZ {
            for rx in minRX...maxRX {
                coords.append(RegionCoord(rx: rx, rz: rz))
            }
        }

        let dim = selectedDimension
        let tiles = await biomeTileCache.tiles(seed: seed, dimension: dim, coords: coords)
        guard !Task.isCancelled, selectedDimension == dim else { return }
        biomeTiles = tiles
    }

    public func recomputeNearestStructures(force: Bool = false) {
        guard let seed = effectiveSeed else {
            nearestStructures = []
            return
        }
        let origin = guideOrigin
        let bucketX = Int(floor(origin.x / 8.0))
        let bucketZ = Int(floor(origin.z / 8.0))
        if !force, let last = lastStructureOrigin,
           last.seed == seed,
           last.dim == selectedDimension,
           last.x == bucketX,
           last.z == bucketZ,
           last.mask == enabledStructures
        {
            return
        }
        lastStructureOrigin = (seed, selectedDimension, bucketX, bucketZ, enabledStructures)
        nearestStructures = StructureLocator.nearestStructures(
            seed: seed,
            dimension: selectedDimension,
            originX: origin.x,
            originZ: origin.z,
            enabledCategories: enabledStructures
        )
    }

    public func highlightStructure(_ structure: LocatedStructure) {
        if highlightedStructureID == structure.id {
            highlightedStructureID = nil
        } else {
            highlightedStructureID = structure.id
        }
    }

    public func focusStructure(_ structure: LocatedStructure) {
        highlightedStructureID = structure.id
        isFollowing = false
        cameraX = Double(structure.x)
        cameraZ = Double(structure.z)
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func panCameraEnded() {
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func zoomBy(factor: Double, anchorScreenPoint: CGPoint? = nil, in size: CGSize? = nil) {
        let oldZoom = zoom
        let newZoom = min(16.0, max(0.15, oldZoom * factor))
        guard abs(newZoom - oldZoom) > 0.0001 else { return }

        if let anchor = anchorScreenPoint, let size, size.width > 0, size.height > 0 {
            let dsx = Double(anchor.x) - Double(size.width) * 0.5
            let dsy = Double(anchor.y) - Double(size.height) * 0.5
            if abs(dsx) > 12 || abs(dsy) > 12 {
                isFollowing = false
            }

            switch viewMode {
            case .topDown2D:
                let worldX = cameraX + dsx / oldZoom
                let worldZ = cameraZ + dsy / oldZoom
                cameraX = worldX - dsx / newZoom
                cameraZ = worldZ - dsy / newZoom
            case .isometric25D:
                let oldProj = IsometricProjection(
                    cameraX: cameraX,
                    cameraZ: cameraZ,
                    baseY: Double(min(64, sliceMaxY)),
                    zoom: oldZoom,
                    rotation: isoRotation,
                    viewportSize: size
                )
                let newProj = IsometricProjection(
                    cameraX: cameraX,
                    cameraZ: cameraZ,
                    baseY: Double(min(64, sliceMaxY)),
                    zoom: newZoom,
                    rotation: isoRotation,
                    viewportSize: size
                )
                let (oldDX, oldDZ) = oldProj.screenDeltaToWorld(dsx: dsx, dsy: dsy)
                let (newDX, newDZ) = newProj.screenDeltaToWorld(dsx: dsx, dsy: dsy)
                cameraX += oldDX - newDX
                cameraZ += oldDZ - newDZ
            }
        }

        zoom = newZoom
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func recenterOnSelectedPlayer() {
        guard let player = selectedPlayer else { return }
        isFollowing = true
        if selectedDimension != player.dimension {
            selectedDimension = player.dimension
        }
        cameraX = player.x
        cameraZ = player.z
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func recenterOnSpawn() {
        isFollowing = false
        cameraX = Double(worldMetadata?.spawnX ?? 0)
        cameraZ = Double(worldMetadata?.spawnZ ?? 0)
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleIsometricRender()
        }
    }

    public func toggleStructure(_ category: StructureCategory) {
        if enabledStructures.contains(category) {
            enabledStructures.remove(category)
        } else {
            enabledStructures.insert(category)
        }
        recomputeNearestStructures(force: true)
    }
}
