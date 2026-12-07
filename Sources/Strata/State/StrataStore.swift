import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class StrataStore {
    public static let defaultFallbackWorldCandidates = [
        "/Users/yuki/foundry/pumpkin-server/JOIN THIS WORLD",
        "/Users/yuki/foundry/pumpkin-server/world",
    ]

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
    public var biomeTileWorldSize: Int = RegionSurface.size
    public var voxelChunkMeshes: [ChunkCoord: ChunkMeshData] = [:]
    public var voxelCacheEpoch: Int = 0
    public var voxelMeshRevision: Int = 0

    public var viewMode: MapViewMode = .topDown2D {
        didSet {
            if oldValue != viewMode, viewMode == .isometric25D {
                scheduleVoxelMeshBuild()
            }
        }
    }

    public var isoRotation: IsometricRotation = .northEast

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
    private var voxelMeshTask: Task<Void, Never>?
    private var sliceRefreshTask: Task<Void, Never>?
    private var lastLiveModDate: Date?
    private var lastLoadedWorldPath: String?
    private var didAutoCenterOnExploredRegion: Bool = false
    private var lastVoxelCacheContext: (path: String, dim: Dimension, maxY: Int, seed: Int64?)?
    private var lastStructureOrigin: (seed: Int64, dim: Dimension, x: Int, z: Int, mask: Set<StructureCategory>)?

    public init() {}

    public var effectiveWorldPath: String {
        if useManualOverride, !manualWorldPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return manualWorldPath.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let path = liveState?.worldPath, !path.isEmpty {
            return path
        }
        for candidate in Self.defaultFallbackWorldCandidates {
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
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
        voxelMeshTask?.cancel()
        voxelMeshTask = nil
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
            scheduleVoxelMeshBuild()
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
            didAutoCenterOnExploredRegion = false
            worldMetadata = WorldMetadata.load(from: URL(fileURLWithPath: path))
            recomputeNearestStructures()
            Task {
                await refreshRegionsNow()
                await refreshBiomeTilesIfNeeded()
                if viewMode == .isometric25D {
                    scheduleVoxelMeshBuild(resetCache: true)
                }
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

        // On first load of a world with explored regions, center on the densest explored region if not following a player
        if !didAutoCenterOnExploredRegion, !isFollowing, let densest = updated.values.max(by: { $0.chunkCount < $1.chunkCount }) {
            didAutoCenterOnExploredRegion = true
            cameraX = Double(densest.coord.rx * RegionSurface.size + RegionSurface.size / 2)
            cameraZ = Double(densest.coord.rz * RegionSurface.size + RegionSurface.size / 2)
            recomputeNearestStructures(force: true)
            scheduleBiomeRefresh()
        }

        if viewMode == .isometric25D {
            scheduleVoxelMeshBuild()
        }
    }

    public func scheduleSliceRefresh() {
        if viewMode == .isometric25D {
            scheduleVoxelMeshBuild(resetCache: true)
        }
        sliceRefreshTask?.cancel()
        sliceRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await self?.refreshRegionsNow()
        }
    }

    private var adaptiveVoxelChunkRadius: Int {
        if zoom >= 4.0 { return 5 }
        if zoom >= 2.0 { return 7 }
        if zoom >= 1.0 { return 9 }
        return 12
    }

    public func scheduleVoxelMeshBuild(resetCache: Bool = false) {
        guard viewMode == .isometric25D else { return }
        let path = effectiveWorldPath
        let dim = selectedDimension
        let maxY = sliceMaxY
        let seed = effectiveSeed
        let camX = cameraX
        let camZ = cameraZ
        let centerCX = Int(floor(camX / 16.0))
        let centerCZ = Int(floor(camZ / 16.0))
        let radius = adaptiveVoxelChunkRadius

        let contextChanged = lastVoxelCacheContext.map {
            $0.path != path || $0.dim != dim || $0.maxY != maxY || $0.seed != seed
        } ?? true

        if resetCache || contextChanged {
            lastVoxelCacheContext = (path, dim, maxY, seed)
            voxelChunkMeshes.removeAll(keepingCapacity: true)
            voxelCacheEpoch &+= 1
            voxelMeshRevision &+= 1
        }

        // Collect only missing chunks around camera, ordered nearest-first
        var missing: [ChunkCoord] = []
        missing.reserveCapacity((radius * 2 + 1) * (radius * 2 + 1))
        for dz in -radius...radius {
            for dx in -radius...radius {
                let coord = ChunkCoord(cx: centerCX + dx, cz: centerCZ + dz)
                if voxelChunkMeshes[coord] == nil {
                    missing.append(coord)
                }
            }
        }
        guard !missing.isEmpty else { return }

        missing.sort { lhs, rhs in
            let dl = (lhs.cx - centerCX) * (lhs.cx - centerCX) + (lhs.cz - centerCZ) * (lhs.cz - centerCZ)
            let dr = (rhs.cx - centerCX) * (rhs.cx - centerCX) + (rhs.cz - centerCZ) * (rhs.cz - centerCZ)
            return dl < dr
        }

        let regionDir: URL? = path.isEmpty
            ? nil
            : WorldMetadata.regionDirectory(worldURL: URL(fileURLWithPath: path), dimension: dim)
        let targetEpoch = voxelCacheEpoch
        let batchSize = 20
        let maxCachedChunks = 640

        voxelMeshTask?.cancel()
        voxelMeshTask = Task { [weak self] in
            var index = 0
            while index < missing.count {
                if Task.isCancelled { return }
                let end = min(index + batchSize, missing.count)
                let batch = Array(missing[index..<end])
                index = end

                let built = await Task.detached(priority: .userInitiated) {
                    VoxelMeshBuilder.buildChunkMeshes(
                        coords: batch,
                        regionDirectory: regionDir,
                        maxY: maxY,
                        dimension: dim,
                        seed: seed
                    )
                }.value

                if Task.isCancelled { return }
                guard let self, self.voxelCacheEpoch == targetEpoch else { return }

                for (coord, mesh) in built {
                    self.voxelChunkMeshes[coord] = mesh
                }

                // Evict farthest chunks if cache grows past budget
                if self.voxelChunkMeshes.count > maxCachedChunks {
                    let curCX = Int(floor(self.cameraX / 16.0))
                    let curCZ = Int(floor(self.cameraZ / 16.0))
                    let sortedKeys = self.voxelChunkMeshes.keys.sorted { a, b in
                        let da = (a.cx - curCX) * (a.cx - curCX) + (a.cz - curCZ) * (a.cz - curCZ)
                        let db = (b.cx - curCX) * (b.cx - curCX) + (b.cz - curCZ) * (b.cz - curCZ)
                        return da > db
                    }
                    let toRemove = self.voxelChunkMeshes.count - maxCachedChunks
                    for k in sortedKeys.prefix(toRemove) {
                        self.voxelChunkMeshes.removeValue(forKey: k)
                    }
                }

                self.voxelMeshRevision &+= 1
            }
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

        // Switch to coarser 2048-block tiles when zoomed far out so the entire viewport stays filled
        let tileWorldSize = zoom < 0.45 ? (RegionSurface.size * 4) : RegionSurface.size
        let tileSizeD = Double(tileWorldSize)

        let halfW = (viewportSize.width * 0.5) / max(zoom, 0.15)
        let halfH = (viewportSize.height * 0.5) / max(zoom, 0.15)
        let minRX = Int(floor((cameraX - halfW) / tileSizeD)) - 1
        let maxRX = Int(floor((cameraX + halfW) / tileSizeD)) + 1
        let minRZ = Int(floor((cameraZ - halfH) / tileSizeD)) - 1
        let maxRZ = Int(floor((cameraZ + halfH) / tileSizeD)) + 1

        let spanX = maxRX - minRX + 1
        let spanZ = maxRZ - minRZ + 1
        guard spanX * spanZ <= 256 else { return }

        var coords: [RegionCoord] = []
        coords.reserveCapacity(spanX * spanZ)
        for rz in minRZ...maxRZ {
            for rx in minRX...maxRX {
                coords.append(RegionCoord(rx: rx, rz: rz))
            }
        }

        let dim = selectedDimension
        let tiles = await biomeTileCache.tiles(
            seed: seed,
            dimension: dim,
            coords: coords,
            tileWorldSize: tileWorldSize
        )
        guard !Task.isCancelled, selectedDimension == dim else { return }
        biomeTileWorldSize = tileWorldSize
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
            scheduleVoxelMeshBuild()
        }
    }

    public func panCameraEnded() {
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleVoxelMeshBuild()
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
            scheduleVoxelMeshBuild()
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
            scheduleVoxelMeshBuild()
        }
    }

    public func recenterOnSpawn() {
        isFollowing = false
        cameraX = Double(worldMetadata?.spawnX ?? 0)
        cameraZ = Double(worldMetadata?.spawnZ ?? 0)
        recomputeNearestStructures()
        scheduleBiomeRefresh()
        if viewMode == .isometric25D {
            scheduleVoxelMeshBuild()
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
