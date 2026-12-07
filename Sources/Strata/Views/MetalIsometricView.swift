import Metal
import MetalKit
import SwiftUI
import simd

/// Hardware-accelerated Metal 3D orthographic isometric voxel renderer with per-chunk GPU buffer caching.
/// Uses the exact same projection equations as `IsometricProjection` so SwiftUI overlays align pixel-for-pixel.
public struct MetalIsometricView: NSViewRepresentable {
    public let chunkMeshes: [ChunkCoord: ChunkMeshData]
    public let cacheEpoch: Int
    public let meshRevision: Int
    public let cameraX: Double
    public let cameraZ: Double
    public let baseY: Double
    public let zoom: Double
    public let rotation: IsometricRotation
    public let dimension: Dimension

    public init(
        chunkMeshes: [ChunkCoord: ChunkMeshData],
        cacheEpoch: Int,
        meshRevision: Int,
        cameraX: Double,
        cameraZ: Double,
        baseY: Double,
        zoom: Double,
        rotation: IsometricRotation,
        dimension: Dimension
    ) {
        self.chunkMeshes = chunkMeshes
        self.cacheEpoch = cacheEpoch
        self.meshRevision = meshRevision
        self.cameraX = cameraX
        self.cameraZ = cameraZ
        self.baseY = baseY
        self.zoom = zoom
        self.rotation = rotation
        self.dimension = dimension
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 1
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = context.coordinator
        context.coordinator.setup(device: view.device, view: view)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        let coord = context.coordinator
        if coord.uploadedEpoch != cacheEpoch || coord.uploadedRevision != meshRevision {
            coord.syncChunks(chunkMeshes, epoch: cacheEpoch)
            coord.uploadedEpoch = cacheEpoch
            coord.uploadedRevision = meshRevision
        }
        coord.cameraX = Float(cameraX)
        coord.cameraZ = Float(cameraZ)
        coord.baseY = Float(baseY)
        coord.zoom = Float(zoom)
        coord.rotation = rotation
        coord.dimension = dimension
        nsView.setNeedsDisplay(nsView.bounds)
    }

    public final class Coordinator: NSObject, MTKViewDelegate {
        private struct Uniforms {
            var camera: SIMD4<Float>     // (cameraX, baseY, cameraZ, zoom)
            var viewport: SIMD4<Float>   // (width, height, tileWidth, tileHeight)
            var params: SIMD4<Float>     // (heightScale, rot00, rot01, rot10)
            var params2: SIMD4<Float>    // (rot11, 0, 0, 0)
        }

        private struct ChunkGPUBuffers {
            let opaqueBuffer: MTLBuffer?
            let opaqueCount: Int
            let waterBuffer: MTLBuffer?
            let waterCount: Int
        }

        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var opaquePipeline: MTLRenderPipelineState?
        private var waterPipeline: MTLRenderPipelineState?
        private var opaqueDepthState: MTLDepthStencilState?
        private var waterDepthState: MTLDepthStencilState?

        private var gpuChunks: [ChunkCoord: ChunkGPUBuffers] = [:]

        var uploadedEpoch: Int = -1
        var uploadedRevision: Int = -1
        var cameraX: Float = 0
        var cameraZ: Float = 0
        var baseY: Float = 64
        var zoom: Float = 1.5
        var rotation: IsometricRotation = .northEast
        var dimension: Dimension = .overworld

        func setup(device: MTLDevice?, view: MTKView) {
            guard let device else { return }
            self.device = device
            self.commandQueue = device.makeCommandQueue()

            let shaderSource = """
            #include <metal_stdlib>
            using namespace metal;

            struct VoxelVertexIn {
                float3 position;
                float4 color;
                float4 topTintAndFlag;
                float2 faceUV;
                float ao;
                float pad;
            };

            struct Uniforms {
                float4 camera;    // (cameraX, baseY, cameraZ, zoom)
                float4 viewport;  // (width, height, tileWidth, tileHeight)
                float4 params;    // (heightScale, rot00, rot01, rot10)
                float4 params2;   // (rot11, 0, 0, 0)
            };

            struct VertexOut {
                float4 position [[position]];
                float4 color;
                float4 topTintAndFlag;
                float2 faceUV;
                float ao;
            };

            vertex VertexOut voxel_vertex(
                const device VoxelVertexIn* vertices [[buffer(0)]],
                constant Uniforms& u [[buffer(1)]],
                uint vid [[vertex_id]]
            ) {
                VoxelVertexIn v = vertices[vid];
                float dx = v.position.x - u.camera.x;
                float dy = v.position.y - u.camera.y;
                float dz = v.position.z - u.camera.z;

                float rx = dx * u.params.y + dz * u.params.z;
                float rz = dx * u.params.w + dz * u.params2.x;

                float halfW = max(u.viewport.x * 0.5, 1.0);
                float halfH = max(u.viewport.y * 0.5, 1.0);
                float sx = (rx - rz) * u.viewport.z;
                float sy = (rx + rz) * u.viewport.w - dy * u.params.x;

                float ndcX = sx / halfW;
                float ndcY = -sy / halfH;
                float depth = clamp(0.5 - (rx + rz) * 0.00035 - dy * 0.00065, 0.0001, 0.9999);

                VertexOut out;
                out.position = float4(ndcX, ndcY, depth, 1.0);
                out.color = v.color;
                out.topTintAndFlag = v.topTintAndFlag;
                out.faceUV = v.faceUV;
                out.ao = v.ao;
                return out;
            }

            fragment float4 voxel_fragment(VertexOut in [[stage_in]]) {
                float3 rgb = in.color.rgb;
                float flag = in.topTintAndFlag.w;

                // Procedural grass-cap stripe on top 28% of grass block sides (uNmINeD style)
                if (flag > 0.5 && flag < 1.5) {
                    if (in.faceUV.y > 0.72) {
                        rgb = in.topTintAndFlag.rgb;
                    }
                }

                // Subtle edge bevel to separate individual voxel cubes cleanly
                if (flag < 1.5) {
                    float edge = min(min(in.faceUV.x, 1.0 - in.faceUV.x), min(in.faceUV.y, 1.0 - in.faceUV.y));
                    float bevel = smoothstep(0.0, 0.08, edge);
                    rgb *= mix(0.92, 1.0, bevel);
                }

                rgb *= in.ao;
                return float4(rgb, in.color.a);
            }
            """

            guard let library = try? device.makeLibrary(source: shaderSource, options: nil),
                  let vertFn = library.makeFunction(name: "voxel_vertex"),
                  let fragFn = library.makeFunction(name: "voxel_fragment")
            else { return }

            let opaqueDesc = MTLRenderPipelineDescriptor()
            opaqueDesc.vertexFunction = vertFn
            opaqueDesc.fragmentFunction = fragFn
            opaqueDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            opaqueDesc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
            self.opaquePipeline = try? device.makeRenderPipelineState(descriptor: opaqueDesc)

            let waterDesc = MTLRenderPipelineDescriptor()
            waterDesc.vertexFunction = vertFn
            waterDesc.fragmentFunction = fragFn
            waterDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            waterDesc.colorAttachments[0].isBlendingEnabled = true
            waterDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            waterDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            waterDesc.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
            waterDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            waterDesc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
            self.waterPipeline = try? device.makeRenderPipelineState(descriptor: waterDesc)

            let opaqueDepth = MTLDepthStencilDescriptor()
            opaqueDepth.depthCompareFunction = .lessEqual
            opaqueDepth.isDepthWriteEnabled = true
            self.opaqueDepthState = device.makeDepthStencilState(descriptor: opaqueDepth)

            let waterDepth = MTLDepthStencilDescriptor()
            waterDepth.depthCompareFunction = .lessEqual
            waterDepth.isDepthWriteEnabled = false
            self.waterDepthState = device.makeDepthStencilState(descriptor: waterDepth)
        }

        func syncChunks(_ meshes: [ChunkCoord: ChunkMeshData], epoch: Int) {
            guard let device else { return }
            if epoch != uploadedEpoch {
                gpuChunks.removeAll(keepingCapacity: true)
            }

            // Remove evicted chunks
            for coord in Array(gpuChunks.keys) where meshes[coord] == nil {
                gpuChunks.removeValue(forKey: coord)
            }

            // Upload only newly arrived chunks
            let stride = MemoryLayout<VoxelVertex>.stride
            for (coord, mesh) in meshes where gpuChunks[coord] == nil {
                let opaqueBuf: MTLBuffer?
                if !mesh.opaqueVertices.isEmpty {
                    opaqueBuf = mesh.opaqueVertices.withUnsafeBytes { ptr in
                        device.makeBuffer(
                            bytes: ptr.baseAddress!,
                            length: mesh.opaqueVertices.count * stride,
                            options: .storageModeShared
                        )
                    }
                } else {
                    opaqueBuf = nil
                }

                let waterBuf: MTLBuffer?
                if !mesh.waterVertices.isEmpty {
                    waterBuf = mesh.waterVertices.withUnsafeBytes { ptr in
                        device.makeBuffer(
                            bytes: ptr.baseAddress!,
                            length: mesh.waterVertices.count * stride,
                            options: .storageModeShared
                        )
                    }
                } else {
                    waterBuf = nil
                }

                gpuChunks[coord] = ChunkGPUBuffers(
                    opaqueBuffer: opaqueBuf,
                    opaqueCount: mesh.opaqueVertices.count,
                    waterBuffer: waterBuf,
                    waterCount: mesh.waterVertices.count
                )
            }
        }

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay(view.bounds)
        }

        public func draw(in view: MTKView) {
            guard let commandQueue,
                  let renderPass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let opaquePipeline,
                  let waterPipeline,
                  let opaqueDepthState,
                  let waterDepthState
            else { return }

            let bg: MTLClearColor = switch dimension {
            case .overworld: MTLClearColor(red: 0.07, green: 0.10, blue: 0.14, alpha: 1.0)
            case .nether: MTLClearColor(red: 0.15, green: 0.06, blue: 0.06, alpha: 1.0)
            case .end: MTLClearColor(red: 0.08, green: 0.06, blue: 0.13, alpha: 1.0)
            }
            renderPass.colorAttachments[0].clearColor = bg
            renderPass.depthAttachment.clearDepth = 1.0

            guard let cmdBuf = commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: renderPass)
            else { return }

            let boundsSize = view.bounds.size
            let tileW = zoom * 0.85
            let tileH = zoom * 0.425
            let heightScale = zoom * 1.35

            let (r00, r01, r10, r11): (Float, Float, Float, Float) = switch rotation {
            case .northEast: (1, 0, 0, 1)
            case .southEast: (0, 1, -1, 0)
            case .southWest: (-1, 0, 0, -1)
            case .northWest: (0, -1, 1, 0)
            }

            var uniforms = Uniforms(
                camera: SIMD4<Float>(cameraX, baseY, cameraZ, zoom),
                viewport: SIMD4<Float>(Float(boundsSize.width), Float(boundsSize.height), tileW, tileH),
                params: SIMD4<Float>(heightScale, r00, r01, r10),
                params2: SIMD4<Float>(r11, 0, 0, 0)
            )

            // Pass 1: All cached opaque chunk meshes
            encoder.setRenderPipelineState(opaquePipeline)
            encoder.setDepthStencilState(opaqueDepthState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            for chunk in gpuChunks.values {
                if chunk.opaqueCount > 0, let buf = chunk.opaqueBuffer {
                    encoder.setVertexBuffer(buf, offset: 0, index: 0)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: chunk.opaqueCount)
                }
            }

            // Pass 2: All cached translucent water meshes
            encoder.setRenderPipelineState(waterPipeline)
            encoder.setDepthStencilState(waterDepthState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            for chunk in gpuChunks.values {
                if chunk.waterCount > 0, let buf = chunk.waterBuffer {
                    encoder.setVertexBuffer(buf, offset: 0, index: 0)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: chunk.waterCount)
                }
            }

            encoder.endEncoding()
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
    }
}
