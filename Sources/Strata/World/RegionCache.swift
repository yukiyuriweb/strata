import CoreGraphics
import Foundation

public struct RenderedRegion: @unchecked Sendable {
    public let coord: RegionCoord
    public let modifiedAt: Date
    public let chunkCount: Int
    public let surface: RegionSurface
    public let image: CGImage
}

public actor RegionCache {
    private var entries: [RegionCoord: RenderedRegion] = [:]
    private var currentDirectory: URL?
    private var currentMaxY: Int = 320

    public init() {}

    public func clear() {
        entries.removeAll()
        currentDirectory = nil
    }

    /// Scans `regionDirectory` and reloads only `.mca` files that are new or have a newer modification date.
    public func refresh(regionDirectory: URL, maxY: Int = 320) async -> [RegionCoord: RenderedRegion] {
        if currentDirectory != regionDirectory || currentMaxY != maxY {
            entries.removeAll()
            currentDirectory = regionDirectory
            currentMaxY = maxY
        }

        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: regionDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            entries.removeAll()
            return entries
        }

        var discovered: [RegionCoord: (URL, Date)] = [:]
        for url in urls {
            guard let coord = RegionCoord.parse(fileName: url.lastPathComponent) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modDate = values?.contentModificationDate ?? .distantPast
            discovered[coord] = (url, modDate)
        }

        // Remove deleted regions
        for existing in Array(entries.keys) where discovered[existing] == nil {
            entries.removeValue(forKey: existing)
        }

        // Determine regions that need parsing
        var pending: [(RegionCoord, URL, Date)] = []
        for (coord, (url, modDate)) in discovered {
            if let cached = entries[coord], cached.modifiedAt == modDate {
                continue
            }
            pending.append((coord, url, modDate))
        }

        if !pending.isEmpty {
            let loaded: [RenderedRegion] = await withTaskGroup(of: RenderedRegion?.self) { group in
                for (coord, url, modDate) in pending {
                    let sliceY = maxY
                    group.addTask {
                        let surface: RegionSurface?
                        if url.pathExtension == "pump" {
                            surface = PumpParser.parseRegionSurface(url: url, coord: coord, modifiedAt: modDate, maxY: sliceY)
                        } else {
                            surface = AnvilParser.parseRegion(url: url, coord: coord, modifiedAt: modDate, maxY: sliceY)
                        }
                        guard let surface,
                              surface.chunkCount > 0,
                              let image = surface.renderCGImage()
                        else { return nil }
                        return RenderedRegion(
                            coord: coord,
                            modifiedAt: modDate,
                            chunkCount: surface.chunkCount,
                            surface: surface,
                            image: image
                        )
                    }
                }
                var results: [RenderedRegion] = []
                for await item in group {
                    if let item { results.append(item) }
                }
                return results
            }

            for item in loaded {
                entries[item.coord] = item
            }
        }

        return entries
    }
}
