import UIKit
import Metal
import QuartzCore

// The guest supplies top-down, premultiplied RGBA. Keep its storage alive only
// until upload. Swift arrays share the snapshot until the next guest write.
struct GuestFrame {
    let bytes: [UInt8]
    let width: Int
    let height: Int

    func image() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

final class MetalDisplay {
    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var free: [MTLTexture] = []
    private var inFlight = 0
    private var waiting: GuestFrame?
    private var disabled = false
    var fallback: ((GuestFrame) -> Void)?
    var rendered: (() -> Void)?

    // Metal's viewport starts at the top left. A single full-screen triangle
    // covers the guest image without seams, including non-square viewports.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 pos [[position]]; float2 uv; };
    vertex Vertex canvasVertex(uint idx [[vertex_id]]) {
        float2 uv = float2(float((idx << 1u) & 2u), float(idx & 2u));
        Vertex v;
        v.pos = float4(uv.x * 2.0f - 1.0f, 1.0f - 2.0f * uv.y, 0.0f, 1.0f);
        v.uv = uv;
        return v;
    }
    fragment half4 canvasPixel(Vertex v [[stage_in]], texture2d<half> frame [[texture(0)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        return half4(frame.sample(s, v.uv).rgb, 1.0h);
    }
    """

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let shaders = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = shaders.makeFunction(name: "canvasVertex")
        desc.fragmentFunction = shaders.makeFunction(name: "canvasPixel")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let state = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = state
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
    }

    private func fail(_ frame: GuestFrame) {
        disabled = true
        layer.isHidden = true
        free.removeAll()
        fallback?(waiting ?? frame)
        waiting = nil
    }

    func draw(_ frame: GuestFrame) {
        if disabled { fallback?(frame); return }
        if inFlight >= 2 { waiting = frame; return }
        let w = frame.width, h = frame.height
        let size = CGSize(width: w, height: h)
        if layer.drawableSize != size { layer.drawableSize = size }
        free.removeAll { $0.width != w || $0.height != h }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        guard let texture = free.popLast() ?? device.makeTexture(descriptor: desc),
              let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else {
            fail(frame)
            return
        }
        frame.bytes.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: w * 4)
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            fail(frame)
            return
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        inFlight += 1
        command.present(drawable)
        command.addCompletedHandler { [weak self] buffer in
            let ok = buffer.status == .completed
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.disabled else { return }
                self.inFlight -= 1
                guard ok else { self.fail(frame); return }
                self.free.append(texture)
                self.rendered?()
                if let latest = self.waiting {
                    self.waiting = nil
                    self.draw(latest)
                }
            }
        }
        command.commit()
    }
}
