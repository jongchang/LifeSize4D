// SplatHarness — macOS command-line renderer that uses the same SplatCore code and the same
// Metal shader source as the visionOS app. No signing needed:
//
//   cd Renderer
//   swift run -c release SplatHarness --asset <file.splatv> --t 0.25 --out ../out/g1/metal_t025
//
// Options:
//   --t <0..1>            time (default 0)
//   --yaw/--elev/--dist   orbit camera, same as tools/ref_render.py (file space, OpenCV-style camera)
//   --turn <deg>          then turn the orbit camera right about its own up axis, so the object moves to the left
//   --size <px>           square image size (default 800), --focal <px> (default = size)
//   --color gamma|linear  blend space (default gamma = web look)
//   --stereo              render two views (IPD 63 mm) with vertex amplification into a 2-layer target
//   --world               render the grounded, real-size object in a y-up world (head-height camera)
//   --real-height <m>     real height used with --world / --ground (default: sidecar meta or 1.0)
//   --meta <file>         sidecar meta.json (default: <asset>.meta.json next to the asset)
//   --world-dist <m>      distance of the object in --world mode (default 1.5)
//   --ground              print grounding numbers (file height, scale, lowest point per t)
//   --stride              print how far the body moves inside the file over t = 0 -> 1 (stride for path following,
//                         docs/INTERACTION.md 6.3), then exit without rendering
//   --bench <frames>      time sort / encode / GPU over an animated sequence
//   --no-depth            skip the depth pass
//   --depth-cull          cull the depth pass analytically (issue #5): same depth, fewer fragments
//   --mip-filter          2D Mip filter (issue #88 T2): splats about a pixel wider and fainter by the same factor
//   --tangent-plane       project splats onto the plane facing the eye (issue #88 T1), evaluated per pixel ray
//   --edge-depth          give every pixel with color (alpha > 1/255) a depth: object centroid depth where nothing wrote
//                         depth (issue #50). Off by default, so the output is the same as before
//   --solid               ignore the temporal opacity (what the app does for assets with uniform trbf)
//   --extras              with --world: fake floor grid, contact shadow and a test box occluder (G3s/G4 paths)
//   --splat-shadow        with --world --extras: floor shadow from the splats' opacity instead of the contact shadow
//                         (issue #88 T5); also writes <out>_shadow.f32 (transmittance map) and <out>_shadow.json
//   --exposure <x>        color adjustment: brightness multiplier (default 1)
//   --temperature <t>     color adjustment: white balance in [-1, 1], + = warmer (default 0)
//   --saturation <s>      color adjustment: 0 = gray, 1 = unchanged (default 1)
//   --ghost-x <dx>        add a translucent ghost of the object (second object, same t, drawn first as a layer and
//                         composited at --ghost-opacity, issue #9) moved by dx along world x
//   --ghost-z <dz>        ... and dz along world z (+ = toward the viewer). Meters with --world, file units otherwise
//   --ghost-opacity <a>   opacity of the ghost as a whole (default 0.3 = PlacementComparison.ghostOpacity; 0 hides it)
// Outputs: <out>.png (premultiplied RGB over black; linear mode is sRGB-encoded),
//          <out>.f32 (float32 RGBA, premultiplied, blend space), <out>_depth.png, <out>_depth.f32 (raw depth, float32)

import CoreGraphics
import Foundation
import ImageIO
import Metal
import SplatCore
import UniformTypeIdentifiers
import simd

struct Options {
    var asset = ""
    var t: Float = 0
    var yaw: Float = 0
    var elev: Float = 0
    var turn: Float = 0
    var dist: Float = 3
    var size = 800
    var focal: Float?
    var color = SplatColorMode.gamma
    var stereo = false
    var world = false
    var realHeight: Float?
    var ground = false
    var stride = false
    var bench = 0
    var depth = true
    var isDepthCullEnabled = false
    var isEdgeDepthEnabled = false
    var quality: SplatQuality = []
    var extras = false
    var splatShadow = false
    var solid = false
    var colorAdjustment = ColorAdjustment.neutral
    /// World x / z offset of the ghost from the object; nil = no ghost.
    var ghostOffset: SIMD2<Float>?
    var ghostOpacity = PlacementComparison.ghostOpacity
    var meta: String?
    var worldDist: Float = 1.5
    var out = "out"
}

func parseOptions() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    func value(_ name: String) -> String {
        guard !args.isEmpty else { fatalError("missing value for \(name)") }
        return args.removeFirst()
    }
    while !args.isEmpty {
        let a = args.removeFirst()
        switch a {
        case "--asset": o.asset = value(a)
        case "--t": o.t = Float(value(a))!
        case "--yaw": o.yaw = Float(value(a))!
        case "--elev": o.elev = Float(value(a))!
        case "--turn": o.turn = Float(value(a))!
        case "--dist": o.dist = Float(value(a))!
        case "--size": o.size = Int(value(a))!
        case "--focal": o.focal = Float(value(a))!
        case "--color": o.color = value(a) == "linear" ? .linear : .gamma
        case "--stereo": o.stereo = true
        case "--world": o.world = true
        case "--real-height": o.realHeight = Float(value(a))!
        case "--ground": o.ground = true
        case "--stride": o.stride = true
        case "--bench": o.bench = Int(value(a))!
        case "--no-depth": o.depth = false
        case "--depth-cull": o.isDepthCullEnabled = true
        case "--edge-depth": o.isEdgeDepthEnabled = true
        case "--mip-filter": o.quality.insert(.mipFilter)
        case "--tangent-plane": o.quality.insert(.tangentPlane)
        case "--extras": o.extras = true
        case "--splat-shadow": o.splatShadow = true
        case "--solid": o.solid = true
        case "--exposure": o.colorAdjustment.exposure = Float(value(a))!
        case "--temperature": o.colorAdjustment.temperature = Float(value(a))!
        case "--saturation": o.colorAdjustment.saturation = Float(value(a))!
        case "--ghost-x": o.ghostOffset = SIMD2(Float(value(a))!, o.ghostOffset?.y ?? 0)
        case "--ghost-z": o.ghostOffset = SIMD2(o.ghostOffset?.x ?? 0, Float(value(a))!)
        case "--ghost-opacity": o.ghostOpacity = Float(value(a))!
        case "--meta": o.meta = value(a)
        case "--world-dist": o.worldDist = Float(value(a))!
        case "--out": o.out = value(a)
        default: fatalError("unknown option \(a)")
        }
    }
    guard !o.asset.isEmpty else { fatalError("--asset is required") }
    return o
}

func writePNG(rgba8: [UInt8], width: Int, height: Int, path: String) {
    let provider = CGDataProvider(data: Data(rgba8) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func linearToSRGB(_ c: Float) -> Float {
    let v = max(c, 0)
    return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
}

let options = parseOptions()
let assetURL = URL(fileURLWithPath: options.asset)
let loadStart = Date()
let asset = try SplatvAsset(url: assetURL)
let loadMs = Date().timeIntervalSince(loadStart) * 1000
let meta = AssetMeta.load(url: options.meta.map { URL(fileURLWithPath: $0) }
    ?? assetURL.deletingPathExtension().appendingPathExtension("meta.json"))
print(String(format: "asset %@: %d splats in file, %d valid, uniform trbf %@, load %.1f ms", asset.name, asset.sourceCount,
             asset.count, asset.hasUniformTrbf ? "yes" : "no", loadMs))

let axis = AxisConvention(meta: meta)
let realHeight = options.realHeight ?? Float(meta?.realHeightM ?? 1.0)

var grounding: GroundingInfo?
if options.ground || options.world {
    let start = Date()
    let g = GroundingInfo.compute(asset: asset, axis: axis, solidOpacity: options.solid)
    let ms = Date().timeIntervalSince(start) * 1000
    grounding = g
    let s = g.scale(realHeightM: realHeight)
    print(String(format: "grounding (%d steps, %.1f ms): up=%@ forward=%@", g.steps, ms, "\(axis.up)", "\(axis.forward)"))
    print(String(format: "  fileHeight(tallest pose) = %.4f file units -> realHeightM = %.3f m, scale = %.4f m/unit", g.fileHeight, realHeight, s))
    print(String(format: "  lowest over all t = %.4f, highest = %.4f, unfiltered lowest = %.4f (floater margin %.4f units = %.1f mm)",
                 g.lowestUp, g.highestUp, g.rawLowestUp, g.lowestUp - g.rawLowestUp, (g.lowestUp - g.rawLowestUp) * s * 1000))
    print(String(format: "  grounding offset = %.4f file units = %.1f mm, center xz = (%.4f, %.4f)",
                 -g.lowestUp, -g.lowestUp * s * 1000, g.centerXZ.x, g.centerXZ.y))
    let lifts = g.lowestUpPerStep.map { ($0 - g.lowestUp) * s * 1000 }
    print("  lowest point above floor per step (mm): " + lifts.enumerated().filter { $0.offset % 6 == 0 }
        .map { String(format: "t=%.1f:%.1f", Float($0.offset) / Float(g.steps - 1), $0.element) }.joined(separator: " "))
    print(String(format: "  max foot lift over t = %.1f mm", lifts.max() ?? 0))
}

if options.stride {
    // Body motion inside the file over one pass t = 0 -> 1, in canonical axes (+y up, +z forward).
    // Two estimates: the centroid of visible splats (pulled around by swinging limbs) and the median of the
    // per-splat horizontal displacement (robust: the torso dominates). Same visibility filter as grounding.
    let g = grounding ?? GroundingInfo.compute(asset: asset, axis: axis, solidOpacity: true)
    let s = g.scale(realHeightM: realHeight)
    let a = axis.fileToCanonical
    let steps = 61
    var visible = [Bool](repeating: false, count: asset.count)
    for i in 0..<asset.count { visible[i] = asset.opacity[i] >= 0.1 }
    func canonical(_ i: Int, _ t: Float) -> SIMD3<Float> { a * asset.position(i, t: t) }
    var centroids = [SIMD3<Float>]()
    for step in 0..<steps {
        let t = Float(step) / Float(steps - 1)
        var sum = SIMD3<Float>(repeating: 0)
        var n: Float = 0
        for i in 0..<asset.count where visible[i] { sum += canonical(i, t); n += 1 }
        centroids.append(sum / max(n, 1))
    }
    var pathLen: Float = 0
    var maxDev: Float = 0
    for k in 1..<steps {
        let d = centroids[k] - centroids[k - 1]
        pathLen += simd_length(SIMD2(d.x, d.z))
        let e = centroids[k] - centroids[0]
        maxDev = max(maxDev, simd_length(SIMD2(e.x, e.z)))
    }
    let net = centroids[steps - 1] - centroids[0]
    var dxs = [Float](), dzs = [Float]()
    for i in 0..<asset.count where visible[i] {
        let d = canonical(i, 1) - canonical(i, 0)
        dxs.append(d.x); dzs.append(d.z)
    }
    func median(_ v: [Float]) -> Float { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    let medX = median(dxs), medZ = median(dzs)
    let mm = s * 1000
    print(String(format: "stride (%d steps, realHeightM %.3f m, scale %.4f m/unit, canonical +z = forward):", steps, realHeight, s))
    print(String(format: "  centroid net t0->t1: forward %+.4f, lateral %+.4f units = forward %+.1f mm, lateral %+.1f mm",
                 net.z, net.x, net.z * mm, net.x * mm))
    print(String(format: "  centroid max excursion from t0 = %.1f mm, horizontal path length = %.1f mm, up change = %+.1f mm",
                 maxDev * mm, pathLen * mm, net.y * mm))
    print(String(format: "  median per-splat displacement t0->t1: forward %+.1f mm, lateral %+.1f mm", medZ * mm, medX * mm))
    // Is the drift linear in t? (Then path following can remove it with c(t) = c0 + t * net.)
    var linResid: Float = 0
    for k in 0..<steps {
        let t = Float(k) / Float(steps - 1)
        let e = centroids[k] - (centroids[0] + t * net)
        linResid = max(linResid, simd_length(SIMD2(e.x, e.z)))
    }
    print(String(format: "  max deviation of the centroid from linear drift c0 + t*net = %.1f mm", linResid * mm))
    let bodyLen = g.fileHeight * s
    print(String(format: "  -> net forward / real height = %.3f (in place if |forward| < 5%% of height = %.0f mm)",
                 net.z * s / bodyLen, 0.05 * bodyLen * 1000))
    exit(0)
}

guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
    fatalError("Metal is not available")
}
let viewCount = options.stereo ? 2 : 1
let config = SplatRenderer.Configuration(colorFormat: .rgba16Float, depthFormat: .depth32Float, viewCount: viewCount)
let compileStart = Date()
let renderer = try SplatRenderer(device: device, configuration: config)
print(String(format: "device %@, shader compile + pipelines %.0f ms", device.name, Date().timeIntervalSince(compileStart) * 1000))
renderer.colorMode = options.color
renderer.isDepthCullEnabled = options.isDepthCullEnabled
renderer.isEdgeDepthEnabled = options.isEdgeDepthEnabled
renderer.quality = options.quality
if options.isEdgeDepthEnabled, !renderer.isEdgeDepthSupported {
    print("edge depth: not supported on this device (\(renderer.edgeDepthUnsupportedReason ?? "unknown")), drawing without it")
}

// Scene and camera.
let size = SIMD2<Float>(Float(options.size), Float(options.size))
let focal = options.focal ?? Float(options.size)
let projection = SplatMath.reverseZProjection(focalPx: SIMD2(focal, focal), sizePx: size)
var model = matrix_identity_float4x4
var centerView: simd_float4x4
var eyeWorld: SIMD3<Float>
if options.world, let g = grounding {
    // Real-size object standing on the floor (y = 0), 1.5 m in front of a 1.6 m tall viewer, facing the viewer.
    model = SplatMath.translation(SIMD3(0, 0, -options.worldDist)) * g.groundedTransform(realHeightM: realHeight)
    eyeWorld = SIMD3(0, 1.6, 0)
    centerView = SplatMath.lookAt(eye: eyeWorld, target: SIMD3(0, realHeight * 0.5, -options.worldDist))
} else {
    let cam = SplatMath.orbitCamera(yawDeg: options.yaw, elevDeg: options.elev, dist: options.dist)
    eyeWorld = cam.position
    let angle = options.turn * .pi / 180
    let turn = simd_float3x3(columns: (SIMD3(cos(angle), 0, -sin(angle)), SIMD3(0, 1, 0), SIMD3(sin(angle), 0, cos(angle))))
    centerView = SplatMath.viewMatrixFromOpenCVCamera(rotation: cam.rotation * turn, position: cam.position)
}
var views: [ViewUniforms] = []
if options.stereo {
    for offset in [Float(-0.0315), Float(0.0315)] {
        // Move the eye along the view's right axis: view = T(-offset) * centerView.
        let v = SplatMath.translation(SIMD3(-offset, 0, 0)) * centerView
        views.append(ViewUniforms(viewMatrix: v, projectionMatrix: projection, viewportSize: size))
    }
} else {
    views.append(ViewUniforms(viewMatrix: centerView, projectionMatrix: projection, viewportSize: size))
}

var objects = [SplatObject(asset: asset, model: model, time: options.t, solidOpacity: options.solid,
                           colorAdjustment: options.colorAdjustment)]
if let offset = options.ghostOffset {
    // Same asset, time and color, moved on the floor and drawn translucent (the app's ghost of the original, issue #9).
    let ghostModel = SplatMath.translation(SIMD3(offset.x, 0, offset.y)) * model
    objects.append(SplatObject(asset: asset, model: ghostModel, time: options.t, solidOpacity: options.solid,
                               colorAdjustment: options.colorAdjustment, opacity: options.ghostOpacity))
    print(String(format: "ghost: offset x %+.3f z %+.3f, opacity %.2f", offset.x, offset.y, options.ghostOpacity))
}
try renderer.setObjects(objects)
if !options.colorAdjustment.isNeutral {
    let c = options.colorAdjustment
    print(String(format: "color adjustment: exposure %.3f, temperature %+.3f, saturation %.3f", c.exposure, c.temperature, c.saturation))
}

// Scene extras (same code paths the visionOS app uses for the room mesh, contact shadow and fake floor).
let extras = try SceneExtrasRenderer(splatRenderer: renderer)
var occluders: [OccluderMesh] = []
if options.extras, options.world {
    // A 0.45 m tall box between the viewer and the object's right half (stand-in for furniture).
    if let box = SceneExtrasRenderer.makeBox(device: device, min: SIMD3(0.05, 0, -options.worldDist + 0.25), max: SIMD3(0.6, 0.45, -options.worldDist + 0.45)) {
        occluders.append(box)
    }
    extras.occluderBiasM = 0
}
let shadowMap = options.splatShadow ? try SplatShadowMap(splatRenderer: renderer) : nil
/// Strength of the splat shadow decal (issue #88 T5), the same value the iPhone app uses.
let splatShadowStrength: Float = 0.6
var shadowCenter = SIMD2<Float>(0, -options.worldDist)

func makeTarget(format: MTLPixelFormat) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: options.size, height: options.size, mipmapped: false)
    if options.stereo {
        d.textureType = .type2DArray
        d.arrayLength = 2
    }
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    return device.makeTexture(descriptor: d)!
}
let colorTexture = makeTarget(format: .rgba16Float)
let depthTexture = makeTarget(format: .depth32Float)

struct FrameTimes { var sortMs = 0.0, encodeMs = 0.0, gpuMs = 0.0, drawCount = 0 }

func renderFrame(t: Float) -> FrameTimes {
    var times = FrameTimes()
    let start = DispatchTime.now().uptimeNanoseconds
    for index in renderer.objects.indices { renderer.updateObject(index, time: t) }
    let commandBuffer = queue.makeCommandBuffer()!
    guard var frame = renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: eyeWorld) else { return times }
    let hasExtras = options.extras && options.world
    if hasExtras, let shadowMap, let centroid = frame.objectCentroidsWorld.first {
        shadowCenter = SIMD2(centroid.x, centroid.z)
        shadowMap.encode(commandBuffer: commandBuffer, frame: frame, center: shadowCenter, floorY: 0)
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = colorTexture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pass.colorAttachments[0].storeAction = .store
    pass.depthAttachment.texture = depthTexture
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 0
    pass.depthAttachment.storeAction = .store
    if options.stereo { pass.renderTargetArrayLength = 2 }
    renderer.configureEdgeDepth(pass: pass, frame: &frame)
    let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)!
    let viewport = MTLViewport(originX: 0, originY: 0, width: Double(options.size), height: Double(options.size), znear: 0, zfar: 1)
    if options.stereo {
        encoder.setViewports([viewport, viewport])
        var mappings = (0..<2).map { MTLVertexAmplificationViewMapping(viewportArrayIndexOffset: UInt32($0), renderTargetArrayIndexOffset: UInt32($0)) }
        encoder.setVertexAmplificationCount(2, viewMappings: &mappings)
    } else {
        encoder.setViewport(viewport)
    }
    // Same order as the app (FrameRenderer): occluders -> translucent layer -> decals -> splats -> edge depth.
    if hasExtras { extras.encodeOccluders(occluders, encoder: encoder, frame: frame) }
    renderer.encodeTranslucentLayer(encoder: encoder, frame: frame)
    if hasExtras, let g = grounding {
        let centroid = frame.objectCentroidsWorld.first ?? SIMD3(0, 0, -options.worldDist)
        let radius = max(g.footprintRMS * g.scale(realHeightM: realHeight) * 2.0, 0.05)
        let contactShadow = FloorDecal.contactShadow(center: SIMD3(centroid.x, 0, centroid.z), radius: radius)
        extras.encodeDecals([.debugGrid(center: SIMD3(0, 0, -options.worldDist))] + (shadowMap == nil ? [contactShadow] : []),
                            encoder: encoder, frame: frame, shouldDrawUnderExistingColor: frame.translucentLayerOpacity != nil)
        if let shadowMap {
            extras.encodeSplatShadow(shadowMap, center: SIMD3(shadowCenter.x, 0, shadowCenter.y), strength: splatShadowStrength,
                                     encoder: encoder, frame: frame)
        }
    }
    renderer.encodeDraw(encoder: encoder, frame: frame, writeDepth: options.depth)
    renderer.encodeEdgeDepth(encoder: encoder, frame: frame)
    encoder.endEncoding()
    renderer.updateViews(views, frame: frame)
    times.encodeMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 - frame.sortMilliseconds
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if let error = commandBuffer.error { fatalError("GPU error: \(error)") }
    times.gpuMs = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
    times.sortMs = frame.sortMilliseconds
    times.drawCount = frame.drawCount
    return times
}

func readColor(slice: Int) -> [Float] {
    let n = options.size * options.size * 4
    var half = [UInt16](repeating: 0, count: n)
    half.withUnsafeMutableBytes { p in
        colorTexture.getBytes(p.baseAddress!, bytesPerRow: options.size * 8, bytesPerImage: options.size * options.size * 8,
                              from: MTLRegionMake2D(0, 0, options.size, options.size), mipmapLevel: 0, slice: slice)
    }
    return half.map { Float(Float16(bitPattern: $0)) }
}

func readDepth(slice: Int) -> [Float] {
    var d = [Float](repeating: 0, count: options.size * options.size)
    d.withUnsafeMutableBytes { p in
        depthTexture.getBytes(p.baseAddress!, bytesPerRow: options.size * 4, bytesPerImage: options.size * options.size * 4,
                              from: MTLRegionMake2D(0, 0, options.size, options.size), mipmapLevel: 0, slice: slice)
    }
    return d
}

/// Writes level 0 of the splat shadow maps as float32 (T, then B * height and B per texel; row 0 = -z edge) and the
/// numbers that made them, for tools/ref_shadow.py.
func saveShadowMap(_ map: SplatShadowMap) {
    func read(_ texture: MTLTexture, channels: Int) -> [Float] {
        let size = texture.width
        let bytesPerRow = size * channels * 2
        guard let buffer = device.makeBuffer(length: bytesPerRow * size, options: .storageModeShared),
              let commandBuffer = queue.makeCommandBuffer(), let blit = commandBuffer.makeBlitCommandEncoder() else { return [] }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: size, height: size, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * size)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        let half = buffer.contents().bindMemory(to: Float16.self, capacity: size * size * channels)
        return (0..<size * size * channels).map { Float(half[$0]) }
    }
    let values = read(map.transmittance, channels: 1) + read(map.heightSums, channels: 2)
    values.withUnsafeBytes { try? Data($0).write(to: URL(fileURLWithPath: options.out + "_shadow.f32")) }
    let modelColumns = (0..<4).flatMap { c in (0..<4).map { r in model[c][r] } }
    let description: [String: Any] = [
        "size": map.transmittance.width, "halfExtentM": map.halfExtentM, "penumbraSlope": map.penumbraSlope, "floorY": 0,
        "center": [shadowCenter.x, shadowCenter.y], "modelColumnMajor": modelColumns, "t": options.t, "solid": options.solid,
        "asset": options.asset]
    if let json = try? JSONSerialization.data(withJSONObject: description, options: [.prettyPrinted, .sortedKeys]) {
        try? json.write(to: URL(fileURLWithPath: options.out + "_shadow.json"))
    }
    print("  wrote \(options.out)_shadow.f32, \(options.out)_shadow.json")
}

func save(slice: Int, suffix: String) {
    let rgba = readColor(slice: slice)
    let base = options.out + suffix
    let url = URL(fileURLWithPath: base + ".f32")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    rgba.withUnsafeBytes { try! Data($0).write(to: url) }
    var bytes = [UInt8](repeating: 255, count: rgba.count)
    for i in 0..<(rgba.count / 4) {
        for c in 0..<3 {
            var v = rgba[i * 4 + c]
            if options.color == .linear { v = linearToSRGB(v) }
            bytes[i * 4 + c] = UInt8(min(max(v, 0), 1) * 255 + 0.5)
        }
    }
    writePNG(rgba8: bytes, width: options.size, height: options.size, path: base + ".png")

    let depth = readDepth(slice: slice)
    // Raw values for exact comparisons (the PNG below is normalized by its own min / max).
    depth.withUnsafeBytes { try! Data($0).write(to: URL(fileURLWithPath: base + "_depth.f32")) }
    let covered = depth.filter { $0 > 0 }
    if let dmax = covered.max(), let dmin = covered.min() {
        var d8 = [UInt8](repeating: 255, count: depth.count * 4)
        for i in 0..<depth.count {
            let v = depth[i] > 0 ? 0.25 + 0.75 * (depth[i] - dmin) / max(dmax - dmin, 1e-9) : 0
            let b = UInt8(min(max(v, 0), 1) * 255)
            d8[i * 4] = b; d8[i * 4 + 1] = b; d8[i * 4 + 2] = b
        }
        writePNG(rgba8: d8, width: options.size, height: options.size, path: base + "_depth.png")
        // depth = near / distance with near = 0.1
        print(String(format: "  depth%@: %d px written, distance %.3f .. %.3f", suffix, covered.count, 0.1 / dmax, 0.1 / dmin))
    } else {
        print("  depth\(suffix): nothing written")
    }
    print("  wrote \(base).png, \(base).f32")
}

if options.bench > 0 {
    _ = renderFrame(t: 0)   // warm up
    var sum = FrameTimes(), worst = FrameTimes()
    for i in 0..<options.bench {
        let phase = Float(i) / Float(options.bench) * 2
        let times = renderFrame(t: phase < 1 ? phase : 2 - phase)
        sum.sortMs += times.sortMs; sum.encodeMs += times.encodeMs; sum.gpuMs += times.gpuMs
        worst.sortMs = max(worst.sortMs, times.sortMs)
        worst.encodeMs = max(worst.encodeMs, times.encodeMs)
        worst.gpuMs = max(worst.gpuMs, times.gpuMs)
    }
    let n = Double(options.bench)
    print(String(format: "bench %d frames, %d splats, %dx%d x %d view(s), depth pass %@, edge depth %@", options.bench,
                 renderer.totalSplatCount, options.size, options.size, viewCount,
                 options.depth ? (options.isDepthCullEnabled ? "on, culled" : "on") : "off",
                 options.isEdgeDepthEnabled && renderer.isEdgeDepthSupported ? "on" : "off"))
    print(String(format: "  cpu sort   avg %.3f ms  max %.3f ms", sum.sortMs / n, worst.sortMs))
    print(String(format: "  cpu encode avg %.3f ms  max %.3f ms", sum.encodeMs / n, worst.encodeMs))
    print(String(format: "  gpu        avg %.3f ms  max %.3f ms", sum.gpuMs / n, worst.gpuMs))
    print("  quality \(options.quality)")
} else {
    let times = renderFrame(t: options.t)
    print(String(format: "render t=%.3f color=%@ draw=%d sort %.3f ms, encode %.3f ms, gpu %.3f ms", options.t,
                 options.color == .linear ? "linear" : "gamma", times.drawCount, times.sortMs, times.encodeMs, times.gpuMs))
    if let failure = renderer.qualityFailure {
        fputs("quality options failed: \(failure)\n", stderr)
        exit(1)
    }
    if options.stereo {
        save(slice: 0, suffix: "_L")
        save(slice: 1, suffix: "_R")
    } else {
        save(slice: 0, suffix: "")
    }
    if let shadowMap { saveShadowMap(shadowMap) }
}
