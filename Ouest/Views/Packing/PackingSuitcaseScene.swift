import RealityKit
import SwiftUI
import UIKit

/// Geometry and materials for the packing suitcase (iOS 18+). Prototype.
///
/// Everything is primitive or generated: rounded boxes for the shell, lid
/// and props, a corrugated panel mesh for the ribbed faces, a torus segment
/// for the charger cable. Surfaces come from four CC0 texture packs in
/// `Resources/Models/Suitcase` (brushed steel, cotton weave, leather,
/// scratched plastic), tinted per part. Units are metres; the floor of the
/// case is y = 0 and the camera is framed so the case fills about 60% of
/// the view width.
@available(iOS 18.0, *)
@MainActor
enum PackingSuitcaseScene {

    // Case dimensions.
    static let width: Float = 0.30
    static let depth: Float = 0.20
    static let height: Float = 0.10
    static let lidHeight: Float = 0.045
    static let wall: Float = 0.006
    static let floorThickness: Float = 0.006
    static let cornerRadius: Float = 0.009
    /// Lid hinge angle when fully open: past vertical, leaning back.
    static let lidOpenAngle: Float = -2.35
    /// Where props are released from.
    static let dropHeight: Float = 0.30
    static let gravity: SIMD3<Float> = [0, -3.2, 0]

    static func build(
        in content: inout RealityViewCameraContent,
        tripName: String,
        destination: String,
        motion: SuitcaseMotion
    ) async {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 30
        camera.camera.near = 0.05
        camera.camera.far = 3
        // Steep enough that the front wall hides little of the floor.
        let target: SIMD3<Float> = [0, 0.07, -0.025]
        camera.look(at: target, from: target + [0, 0.53, 0.45], relativeTo: nil)
        content.add(camera)

        // Lighting: the shared studio image for reflections, and a key light
        // that casts shadows so the pile reads as resting on the floor.
        var lightSource: Entity?
        if let image = RealityStudio.environmentImage(),
           let environment = try? await EnvironmentResource(equirectangular: image, withName: "suitcase-studio") {
            let light = Entity()
            light.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 1.25))
            content.add(light)
            lightSource = light
        }
        let key = DirectionalLight()
        key.light.intensity = 2600
        key.shadow = DirectionalLightComponent.Shadow(maximumDistance: 1, depthBias: 1)
        key.look(at: .zero, from: [-0.35, 0.9, 0.55], relativeTo: nil)
        content.add(key)

        let materials = await SuitcaseMaterials.load(tripName: tripName)

        let root = Entity()
        var simulation = PhysicsSimulationComponent()
        simulation.gravity = gravity
        root.components.set(simulation)

        root.addChild(buildBase(materials))
        root.addChild(buildCasters(materials))
        root.addChild(await buildTag(tripName: tripName, materials))

        let lidPivot = Entity()
        lidPivot.position = [0, height, -depth / 2]
        lidPivot.addChild(await buildLid(destination: destination, materials))
        root.addChild(lidPivot)

        if let lightSource {
            receiveLight(root, from: lightSource)
        }
        content.add(root)

        motion.attach(root: root, lidPivot: lidPivot, lightSource: lightSource, materials: materials)
        motion.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
            motion.tick(event.deltaTime)
        }
    }

    static func receiveLight(_ entity: Entity, from source: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: source))
        }
        for child in entity.children { receiveLight(child, from: source) }
    }

    // MARK: Shell

    private static func buildBase(_ materials: SuitcaseMaterials) -> Entity {
        let base = Entity()
        let metal = materials.steel(tiling: 2)
        let lining = materials.lining()
        let w = width, d = depth, h = height, t = wall

        let floor = ModelEntity(
            mesh: .generateBox(width: w, height: floorThickness, depth: d, cornerRadius: 0.002),
            materials: [lining]
        )
        floor.position = [0, -floorThickness / 2, 0]
        floor.components.set(CollisionComponent(shapes: [.generateBox(width: w, height: floorThickness, depth: d)]))
        floor.components.set(PhysicsBodyComponent(shapes: [], mass: 0, material: shellPhysics(), mode: .static))
        base.addChild(floor)

        // Walls. Each one's collider extends well above the rim so a lively
        // bounce can't carry a prop out of the case.
        let keep: Float = 0.4
        func addWall(size: SIMD3<Float>, at position: SIMD3<Float>) {
            let entity = ModelEntity(
                mesh: .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0.0015),
                materials: [metal]
            )
            entity.position = position
            let collider = ShapeResource.generateBox(size: [size.x, size.y + keep, size.z])
                .offsetBy(translation: [0, keep / 2, 0])
            entity.components.set(CollisionComponent(shapes: [collider]))
            entity.components.set(PhysicsBodyComponent(shapes: [], mass: 0, material: shellPhysics(), mode: .static))
            base.addChild(entity)
        }
        addWall(size: [w, h, t], at: [0, h / 2, d / 2 - t / 2])
        addWall(size: [w, h, t], at: [0, h / 2, -d / 2 + t / 2])
        addWall(size: [t, h, d], at: [w / 2 - t / 2, h / 2, 0])
        addWall(size: [t, h, d], at: [-w / 2 + t / 2, h / 2, 0])

        // Inner lining panels, a hair inside each wall.
        let skin: Float = 0.0008
        func addLining(size: SIMD3<Float>, at position: SIMD3<Float>) {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [lining])
            entity.position = position
            base.addChild(entity)
        }
        let innerW = w - 2 * t, innerD = d - 2 * t, innerH = h - 0.004
        addLining(size: [innerW, innerH, skin], at: [0, innerH / 2, innerD / 2 - skin / 2])
        addLining(size: [innerW, innerH, skin], at: [0, innerH / 2, -innerD / 2 + skin / 2])
        addLining(size: [skin, innerH, innerD], at: [innerW / 2 - skin / 2, innerH / 2, 0])
        addLining(size: [skin, innerH, innerD], at: [-innerW / 2 + skin / 2, innerH / 2, 0])

        // Ribbed faces: front and both sides.
        if let front = corrugatedPanel(width: w - 2 * cornerRadius, height: h - 0.012, ribs: 13, material: metal) {
            front.position = [0, h / 2, d / 2]
            base.addChild(front)
        }
        if let right = corrugatedPanel(width: d - 2 * cornerRadius, height: h - 0.012, ribs: 9, material: metal) {
            right.position = [w / 2, h / 2, 0]
            right.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            base.addChild(right)
        }
        if let left = corrugatedPanel(width: d - 2 * cornerRadius, height: h - 0.012, ribs: 9, material: metal) {
            left.position = [-w / 2, h / 2, 0]
            left.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
            base.addChild(left)
        }
        return base
    }

    /// The lid in its hinge frame: origin on the hinge, +z toward the
    /// front edge, +y up when closed.
    private static func buildLid(destination: String, _ materials: SuitcaseMaterials) async -> Entity {
        let lid = Entity()
        let metal = materials.steel(tiling: 2)
        let w = width, d = depth, lh = lidHeight, t = wall

        func slab(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ material: PhysicallyBasedMaterial) {
            let entity = ModelEntity(
                mesh: .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0.0015),
                materials: [material]
            )
            entity.position = position
            lid.addChild(entity)
        }
        slab([w, t, d], at: [0, lh - t / 2, d / 2], metal)
        slab([w, lh, t], at: [0, lh / 2, d - t / 2], metal)
        slab([w, lh, t], at: [0, lh / 2, t / 2], metal)
        slab([t, lh, d], at: [w / 2 - t / 2, lh / 2, d / 2], metal)
        slab([t, lh, d], at: [-w / 2 + t / 2, lh / 2, d / 2], metal)
        slab([w - 2 * t, 0.0008, d - 2 * t], at: [0, lh - t - 0.0004, d / 2], materials.lining())

        if let top = corrugatedPanel(width: w - 2 * cornerRadius, height: d - 2 * cornerRadius, ribs: 13, material: metal) {
            top.position = [0, lh, d / 2]
            top.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            lid.addChild(top)
        }

        // Destination sticker, slapped on the ribs toward one corner.
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty,
           let color = try? await RealityStudio.colorTexture(StickerArtwork(destination: trimmed), size: CGSize(width: 384, height: 256)),
           let mask = try? await RealityStudio.maskTexture(StickerMask(), size: CGSize(width: 384, height: 256)) {
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: .white, texture: .init(color))
            material.roughness = .init(floatLiteral: 0.55)
            material.metallic = .init(floatLiteral: 0)
            material.blending = .transparent(opacity: .init(scale: 1, texture: .init(mask)))
            let sticker = ModelEntity(mesh: .generatePlane(width: 0.078, height: 0.052), materials: [material])
            sticker.position = [w * 0.22, lh + 0.0028, d * 0.62]
            sticker.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0]) * simd_quatf(angle: -0.18, axis: [0, 0, 1])
            lid.addChild(sticker)
        }
        return lid
    }

    /// The retracted telescoping handle on the right-hand end of the shell
    /// (the case lies on its back, so the handle end points +x) with a
    /// luggage tag hanging from its grip, turned a little toward the camera.
    private static func buildTag(tripName: String, _ materials: SuitcaseMaterials) async -> Entity {
        let handle = Entity()
        let metal = materials.steel(tiling: 1)
        let dark = materials.plastic(tint: UIColor(white: 0.2, alpha: 1), roughness: 0.55)
        let x = width / 2
        let y = height * 0.55

        // Two brushed-steel tubes, each in two telescoping stages, out of
        // their sockets, and a grip bar wider than the tube spacing.
        let alongX = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        for z: Float in [-0.042, 0.042] {
            let socket = ModelEntity(mesh: .generateBox(width: 0.008, height: 0.015, depth: 0.015, cornerRadius: 0.003), materials: [dark])
            socket.position = [x + 0.003, y, z]
            handle.addChild(socket)
            let outer = ModelEntity(mesh: .generateCylinder(height: 0.016, radius: 0.0048), materials: [metal])
            outer.position = [x + 0.014, y, z]
            outer.orientation = alongX
            handle.addChild(outer)
            let inner = ModelEntity(mesh: .generateCylinder(height: 0.018, radius: 0.0036), materials: [metal])
            inner.position = [x + 0.03, y, z]
            inner.orientation = alongX
            handle.addChild(inner)
        }
        let grip = ModelEntity(mesh: .generateBox(width: 0.014, height: 0.013, depth: 0.118, cornerRadius: 0.0055), materials: [dark])
        grip.position = [x + 0.042, y, 0]
        handle.addChild(grip)

        let name = tripName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let texture = try? await RealityStudio.colorTexture(
            TagArtwork(tripName: name.isEmpty ? "Ouest" : name), size: CGSize(width: 256, height: 376)
        ) else { return handle }
        var face = materials.plastic(tint: .white, roughness: 0.5)
        face.baseColor = .init(tint: .white, texture: .init(texture))
        face.textureCoordinateTransform = .init()

        // The tag has flopped forward off the grip and leans against the
        // end of the case, tipped up so the camera can read it. Built
        // facing +z with the strap above, then tilted back and turned
        // toward the front.
        let tag = Entity()
        tag.position = [x + 0.05, y + 0.014, 0.052]
        tag.orientation = simd_quatf(angle: 0.6, axis: [0, 1, 0]) * simd_quatf(angle: -0.8, axis: [1, 0, 0])
        let strap = ModelEntity(
            mesh: .generateBox(width: 0.004, height: 0.02, depth: 0.0012, cornerRadius: 0.0005),
            materials: [materials.leather(tint: UIColor(red: 0.45, green: 0.30, blue: 0.18, alpha: 1), tiling: 2)]
        )
        strap.position = [0, 0.038, 0]
        tag.addChild(strap)
        let card = ModelEntity(
            mesh: .generateBox(width: 0.04, height: 0.058, depth: 0.0014, cornerRadius: 0.003),
            materials: [materials.plastic(tint: UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1), roughness: 0.5)]
        )
        tag.addChild(card)
        let print = ModelEntity(mesh: .generatePlane(width: 0.04, height: 0.058), materials: [face])
        print.position = [0, 0, 0.0008]
        tag.addChild(print)
        handle.addChild(tag)
        return handle
    }

    /// Four double-wheel spinner casters on the corners of the left-hand
    /// end: the case's bottom while it lies on its back. Decoration only.
    private static func buildCasters(_ materials: SuitcaseMaterials) -> Entity {
        let casters = Entity()
        let metal = materials.steel(tiling: 1)
        let rubber = materials.plastic(tint: UIColor(white: 0.13, alpha: 1), roughness: 0.75)
        let hub = materials.plastic(tint: UIColor(white: 0.62, alpha: 1), roughness: 0.4)
        let x = -width / 2
        let sideways = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // cylinder axis along z
        let wheelRadius: Float = 0.014

        for y: Float in [0.024, height - 0.024] {
            for z: Float in [-depth / 2 + 0.028, depth / 2 - 0.028] {
                // A short fork housing on the corner; the wheel pair sits
                // just outside it, about one radius from the shell.
                let housing = ModelEntity(mesh: .generateBox(width: 0.014, height: 0.03, depth: 0.03, cornerRadius: 0.005), materials: [metal])
                housing.position = [x - 0.006, y, z]
                casters.addChild(housing)
                for side: Float in [-0.0065, 0.0065] {
                    let wheel = ModelEntity(mesh: .generateCylinder(height: 0.009, radius: wheelRadius), materials: [rubber])
                    wheel.position = [x - 0.019, y, z + side]
                    wheel.orientation = sideways
                    casters.addChild(wheel)
                    let cap = ModelEntity(mesh: .generateCylinder(height: 0.0095, radius: 0.0065), materials: [hub])
                    cap.position = wheel.position
                    cap.orientation = sideways
                    casters.addChild(cap)
                }
                let axle = ModelEntity(mesh: .generateCylinder(height: 0.024, radius: 0.003), materials: [hub])
                axle.position = [x - 0.019, y, z]
                axle.orientation = sideways
                casters.addChild(axle)
            }
        }
        return casters
    }

    /// A panel in the XY plane facing +Z whose surface rises and falls in
    /// `ribs` cosine ridges across its width. The ridges stand proud of the
    /// face it is laid on.
    private static func corrugatedPanel(
        width: Float, height: Float, ribs: Int, relief: Float = 0.0022, material: PhysicallyBasedMaterial
    ) -> ModelEntity? {
        let columns = ribs * 10
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        let frequency = 2 * Float.pi * Float(ribs) / width

        for column in 0...columns {
            let u = Float(column) / Float(columns)
            let x = (u - 0.5) * width
            let phase = frequency * (x + width / 2)
            let z = relief * 0.5 * (1 + cos(phase))
            let slope = -relief * 0.5 * sin(phase) * frequency
            let normal = simd_normalize(SIMD3<Float>(-slope, 0, 1))
            for (v, y) in [(Float(0), -height / 2), (Float(1), height / 2)] {
                positions.append([x, y, z])
                normals.append(normal)
                uvs.append([u * width / height, v])
            }
        }
        for column in 0..<columns {
            let a = UInt32(column * 2), b = a + 1, c = a + 2, d = a + 3
            indices += [a, c, b, b, c, d]
        }

        var descriptor = MeshDescriptor(name: "corrugated")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.textureCoordinates = MeshBuffer(uvs)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [material])
    }

    /// An open ring of tube: the charger's cable loop. Lies in the XZ plane.
    private static func torusSegment(majorRadius: Float, minorRadius: Float, sweep: Float, segments: Int = 36, sides: Int = 10) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for i in 0...segments {
            let a = sweep * Float(i) / Float(segments)
            let ring = SIMD3<Float>(cos(a), 0, sin(a))
            for j in 0...sides {
                let b = 2 * Float.pi * Float(j) / Float(sides)
                let normal = simd_normalize(ring * cos(b) + SIMD3<Float>(0, sin(b), 0))
                positions.append(ring * majorRadius + normal * minorRadius)
                normals.append(normal)
                uvs.append([Float(i) / Float(segments) * 4, Float(j) / Float(sides)])
            }
        }
        let stride = UInt32(sides + 1)
        for i in 0..<segments {
            for j in 0..<sides {
                let a = UInt32(i) * stride + UInt32(j), b = a + stride
                indices += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "torus")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.textureCoordinates = MeshBuffer(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    // MARK: Props

    /// The shapes a packing item can turn into.
    enum Prop {
        case trainers, bottle, pills, wallet, passport, boardingPass, charger, adapter, earbuds, washBag, shirt, box
        case glassesCase, camera, book, umbrella

        /// Picks a prop from the item's title first, then its category.
        /// Keywords are matched case-insensitively as substrings; the first
        /// rule that hits wins, so "water bottle" lands before "water".
        static func matching(title: String, category: PackingCategory) -> Prop {
            let rules: [(Prop, [String])] = [
                (.trainers, ["shoe", "trainer", "sneaker", "boot", "sandal", "heel"]),
                (.bottle, ["bottle", "water"]),
                (.pills, ["medication", "medicine", "pill", "tablet", "vitamin"]),
                (.wallet, ["wallet", "card", "purse"]),
                (.boardingPass, ["ticket", "booking", "boarding", "itinerary", "reservation"]),
                (.passport, ["passport", "document", "visa"]),
                (.adapter, ["adapter", "adaptor", "plug", "converter"]),
                (.earbuds, ["headphone", "earbud", "airpod", "earphone"]),
                (.charger, ["charger", "cable", "laptop", "phone", "power bank"]),
                (.glassesCase, ["sunglasses", "glasses", "shades", "specs"]),
                (.camera, ["camera", "gopro", "lens", "film"]),
                (.book, ["book", "kindle", "novel", "reading", "guidebook", "notebook", "journal"]),
                (.umbrella, ["umbrella", "brolly", "rain"]),
                (.washBag, ["sunscreen", "toothbrush", "toothpaste", "shampoo", "razor", "deodorant", "makeup", "skincare"]),
                (.shirt, ["jacket", "shirt", "jeans", "trouser", "dress", "jumper", "sweater", "sock", "underwear", "pyjama", "swim"])
            ]
            let lowered = title.lowercased()
            if let hit = rules.first(where: { _, keywords in keywords.contains { lowered.contains($0) } }) {
                return hit.0
            }
            switch category {
            case .essentials: return .wallet
            case .clothing: return .shirt
            case .toiletries: return .washBag
            case .tech: return .charger
            case .documents: return .passport
            case .other: return .box
            }
        }
    }

    /// Builds a prop, sized to pile a dozen or two into the case. All of
    /// them are flat-bottomed so they settle rather than roll. `variant`
    /// picks between tint options. Colours are albedos, not UI tokens, so
    /// they are literals.
    static func prop(for kind: Prop, variant: Int, materials: SuitcaseMaterials) -> ModelEntity {
        func rounded(_ size: SIMD3<Float>, _ radius: Float, _ material: PhysicallyBasedMaterial) -> ModelEntity {
            ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: radius), materials: [material])
        }
        func part(_ size: SIMD3<Float>, _ radius: Float, _ material: PhysicallyBasedMaterial, at position: SIMD3<Float>, turned angle: Float = 0, axis: SIMD3<Float> = [0, 1, 0]) -> ModelEntity {
            let entity = rounded(size, radius, material)
            entity.position = position
            if angle != 0 { entity.orientation = simd_quatf(angle: angle, axis: axis) }
            return entity
        }

        let entity: ModelEntity
        let shape: ShapeResource
        switch kind {
        case .shirt:
            // A folded shirt: a soft slab, a V collar at the back edge and
            // a sleeve fold down one side.
            let tints = [
                UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1),   // Ouest blue
                UIColor(red: 0.49, green: 0.80, blue: 0.98, alpha: 1),   // sky
                UIColor(red: 0.98, green: 0.93, blue: 0.80, alpha: 1)    // cream
            ]
            let tint = tints[variant % tints.count]
            let fabric = materials.fabric(tint: tint)
            let size: SIMD3<Float> = [0.054, 0.014, 0.042]
            entity = rounded(size, 0.005, fabric)
            let seam = materials.fabric(tint: tint.shaded(0.82))
            entity.addChild(part([0.013, 0.0022, 0.0028], 0.001, seam, at: [-0.0045, size.y / 2, -0.014], turned: 0.6))
            entity.addChild(part([0.013, 0.0022, 0.0028], 0.001, seam, at: [0.0045, size.y / 2, -0.014], turned: -0.6))
            entity.addChild(part([0.0024, 0.0016, 0.034], 0.0008, seam, at: [-0.017, size.y / 2, 0.003]))
            shape = .generateBox(size: size)
        case .washBag:
            // A wash bag with a zip along the top.
            let size: SIMD3<Float> = [0.052, 0.03, 0.032]
            let tint = UIColor(red: 0.36, green: 0.72, blue: 0.64, alpha: 1)
            entity = rounded(size, 0.01, materials.plastic(tint: tint, roughness: 0.75))
            let zip = materials.plastic(tint: UIColor(white: 0.22, alpha: 1), roughness: 0.5)
            entity.addChild(part([0.044, 0.0032, 0.0036], 0.0012, zip, at: [0, size.y / 2 - 0.0004, 0]))
            entity.addChild(part([0.006, 0.0022, 0.0028], 0.0008, zip, at: [0.024, size.y / 2 - 0.001, 0.0035]))
            shape = .generateBox(size: size)
        case .passport:
            // A passport: leather booklet with a raised spine and a foil cover.
            let size: SIMD3<Float> = [0.037, 0.0062, 0.051]
            let navy = UIColor(red: 0.10, green: 0.14, blue: 0.36, alpha: 1)
            let leather = materials.leather(tint: navy, tiling: 3)
            entity = rounded(size, 0.0015, leather)
            entity.addChild(part([0.004, size.y + 0.0008, size.z], 0.0015, leather, at: [-size.x / 2 + 0.002, 0, 0]))
            if let cover = materials.passportCover {
                var material = leather
                material.baseColor = .init(tint: .white, texture: .init(cover))
                material.textureCoordinateTransform = .init()
                let face = ModelEntity(mesh: .generatePlane(width: 0.03, height: 0.044), materials: [material])
                face.position = [0.0025, size.y / 2 + 0.0002, 0]
                face.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
                entity.addChild(face)
            }
            shape = .generateBox(size: size)
        case .charger:
            // A charger brick with a loop of cable beside it.
            let size: SIMD3<Float> = [0.03, 0.019, 0.03]
            entity = rounded(size, 0.005, materials.plastic(tint: UIColor(white: 0.94, alpha: 1), roughness: 0.45))
            let dark = materials.plastic(tint: UIColor(white: 0.16, alpha: 1), roughness: 0.6)
            entity.addChild(part([0.009, 0.0035, 0.009], 0.0012, dark, at: [0, size.y / 2 - 0.0006, 0]))
            if let loop = torusSegment(majorRadius: 0.011, minorRadius: 0.0019, sweep: 5.3) {
                let cable = ModelEntity(mesh: loop, materials: [dark])
                cable.position = [0.026, -size.y / 2 + 0.0019, 0.002]
                cable.orientation = simd_quatf(angle: 0.9, axis: [0, 1, 0])
                entity.addChild(cable)
            }
            shape = .generateBox(size: [0.056, size.y, 0.03]).offsetBy(translation: [0.013, 0, 0])
        case .trainers:
            // A pair of trainers side by side, toes toward +z (the camera).
            // Each shoe: a pale rubber wedge sole with a rounded toe, an
            // upper that tapers to the toe box and rises into a heel
            // counter, a lace panel with eyelets, and a blue side stripe.
            let rubber = materials.plastic(tint: UIColor(red: 0.90, green: 0.89, blue: 0.85, alpha: 1), roughness: 0.85)
            let upper = materials.fabric(tint: UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1))
            let panel = materials.fabric(tint: UIColor(red: 0.84, green: 0.85, blue: 0.86, alpha: 1))
            let eyelet = materials.plastic(tint: UIColor(white: 0.18, alpha: 1), roughness: 0.5)
            let stripe = materials.plastic(tint: UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1), roughness: 0.6)
            let soleHeight: Float = 0.009

            func trainer() -> ModelEntity {
                let shoe = rounded([0.022, soleHeight, 0.052], 0.0042, rubber)
                let toeRound = ModelEntity(mesh: .generateCylinder(height: soleHeight, radius: 0.011), materials: [rubber])
                toeRound.position = [0, 0, 0.016]
                shoe.addChild(toeRound)
                // Upper: body, lower toe box, taller heel counter.
                shoe.addChild(part([0.018, 0.016, 0.034], 0.006, upper, at: [0, soleHeight / 2 + 0.008, -0.004]))
                shoe.addChild(part([0.017, 0.011, 0.02], 0.0055, upper, at: [0, soleHeight / 2 + 0.0055, 0.015]))
                shoe.addChild(part([0.018, 0.021, 0.011], 0.0045, upper, at: [0, soleHeight / 2 + 0.0105, -0.018]))
                // Lace panel with three pairs of eyelets.
                let top = soleHeight / 2 + 0.016
                shoe.addChild(part([0.01, 0.0025, 0.02], 0.001, panel, at: [0, top, 0.002]))
                for z: Float in [-0.005, 0.002, 0.009] {
                    for x: Float in [-0.0035, 0.0035] {
                        let dot = ModelEntity(mesh: .generateSphere(radius: 0.0012), materials: [eyelet])
                        dot.position = [x, top + 0.0012, z]
                        shoe.addChild(dot)
                    }
                }
                // Side stripe on both faces, rising toward the heel.
                for x: Float in [-0.0095, 0.0095] {
                    shoe.addChild(part([0.0015, 0.0045, 0.022], 0.0007, stripe, at: [x, soleHeight / 2 + 0.0075, -0.004], turned: 0.32, axis: [1, 0, 0]))
                }
                return shoe
            }

            entity = trainer()
            let right = trainer()
            right.position = [0.027, 0, 0]
            entity.addChild(right)
            shape = .generateBox(size: [0.052, 0.03, 0.056]).offsetBy(translation: [0.0135, 0.012, 0])
        case .box:
            // A small cardboard box with a strip of tape.
            let size: SIMD3<Float> = [0.036, 0.034, 0.036]
            entity = rounded(size, 0.002, materials.cardboard())
            entity.addChild(part([0.0368, 0.0006, 0.009], 0.0002, materials.plastic(tint: UIColor(red: 0.90, green: 0.80, blue: 0.62, alpha: 1), roughness: 0.4), at: [0, size.y / 2, 0]))
            shape = .generateBox(size: size)
        case .bottle:
            // A water bottle lying on its side along x: body, rounded
            // shoulder, neck and a contrasting cap. The box collider keeps
            // it from rolling.
            let body = materials.plastic(tint: UIColor(red: 0.49, green: 0.76, blue: 0.96, alpha: 1), roughness: 0.3, clearcoat: 0.7)
            let cap = materials.plastic(tint: UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1), roughness: 0.4)
            let onSide = simd_quatf(angle: -.pi / 2, axis: [0, 0, 1])   // cylinder axis along +x
            let radius: Float = 0.013
            entity = ModelEntity()
            func tube(_ height: Float, _ r: Float, _ material: PhysicallyBasedMaterial, at x: Float) -> ModelEntity {
                let piece = ModelEntity(mesh: .generateCylinder(height: height, radius: r), materials: [material])
                piece.position = [x, 0, 0]
                piece.orientation = onSide
                return piece
            }
            entity.addChild(tube(0.05, radius, body, at: 0))
            let shoulder = ModelEntity(mesh: .generateSphere(radius: radius), materials: [body])
            shoulder.position = [0.025, 0, 0]
            entity.addChild(shoulder)
            entity.addChild(tube(0.012, 0.007, body, at: 0.036))
            entity.addChild(tube(0.011, 0.0085, cap, at: 0.0465))
            shape = .generateBox(size: [0.077, radius * 2, radius * 2]).offsetBy(translation: [0.0135, 0, 0])
        case .pills:
            // A short amber pill bottle with a white cap, standing up.
            let amber = materials.plastic(tint: UIColor(red: 0.85, green: 0.55, blue: 0.16, alpha: 1), roughness: 0.3, clearcoat: 0.6)
            let white = materials.plastic(tint: UIColor(white: 0.95, alpha: 1), roughness: 0.5)
            entity = ModelEntity(mesh: .generateCylinder(height: 0.03, radius: 0.012), materials: [amber])
            let lid = ModelEntity(mesh: .generateCylinder(height: 0.009, radius: 0.0125), materials: [white])
            lid.position = [0, 0.0195, 0]
            entity.addChild(lid)
            shape = .generateBox(size: [0.025, 0.039, 0.025]).offsetBy(translation: [0, 0.0045, 0])
        case .wallet:
            // A bifold wallet: slim leather slab with a fold line and a
            // card peeking out of one side.
            let size: SIMD3<Float> = [0.05, 0.011, 0.038]
            let leather = materials.leather(tint: UIColor(red: 0.36, green: 0.22, blue: 0.14, alpha: 1), tiling: 3)
            entity = rounded(size, 0.0025, leather)
            let fold = materials.leather(tint: UIColor(red: 0.24, green: 0.14, blue: 0.09, alpha: 1), tiling: 3)
            entity.addChild(part([0.0016, 0.0012, size.z], 0.0005, fold, at: [0, size.y / 2, 0]))
            let card = materials.plastic(tint: UIColor(red: 0.62, green: 0.82, blue: 0.95, alpha: 1), roughness: 0.4)
            entity.addChild(part([0.028, 0.0012, 0.014], 0.0005, card, at: [0.004, 0.002, size.z / 2 + 0.002]))
            shape = .generateBox(size: size)
        case .boardingPass:
            // A boarding pass: thin cream card with the printed face baked
            // on top. The collider is a little thicker than the card so
            // the physics never tunnels through it.
            let size: SIMD3<Float> = [0.07, 0.0012, 0.03]
            entity = rounded(size, 0.0005, materials.plastic(tint: UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1), roughness: 0.6))
            if let print = materials.boardingPass {
                var material = materials.plastic(tint: .white, roughness: 0.6)
                material.baseColor = .init(tint: .white, texture: .init(print))
                material.textureCoordinateTransform = .init()
                let face = ModelEntity(mesh: .generatePlane(width: size.x - 0.002, height: size.z - 0.002), materials: [material])
                face.position = [0, size.y / 2 + 0.0002, 0]
                face.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
                entity.addChild(face)
            }
            shape = .generateBox(size: [size.x, 0.004, size.z])
        case .adapter:
            // A travel adapter: white cube, two flat prongs on the front
            // face, a blue LED on top.
            let size: SIMD3<Float> = [0.034, 0.034, 0.034]
            entity = rounded(size, 0.006, materials.plastic(tint: UIColor(white: 0.95, alpha: 1), roughness: 0.45))
            let prong = materials.plastic(tint: UIColor(white: 0.22, alpha: 1), roughness: 0.4)
            for x: Float in [-0.007, 0.007] {
                entity.addChild(part([0.0022, 0.011, 0.007], 0.0005, prong, at: [x, 0.002, size.z / 2 + 0.0035]))
            }
            let led = ModelEntity(mesh: .generateSphere(radius: 0.0018), materials: [materials.plastic(tint: UIColor(red: 0.25, green: 0.55, blue: 1, alpha: 1), roughness: 0.2, clearcoat: 0.8)])
            led.position = [0.009, size.y / 2, -0.008]
            entity.addChild(led)
            shape = .generateBox(size: size)
        case .earbuds:
            // An earbud case: white pill-shaped box with a dark seam
            // around its middle and a hinge bump at the back.
            let size: SIMD3<Float> = [0.045, 0.022, 0.034]
            let shell = materials.plastic(tint: UIColor(white: 0.96, alpha: 1), roughness: 0.35, clearcoat: 0.4)
            entity = rounded(size, 0.0095, shell)
            let dark = materials.plastic(tint: UIColor(white: 0.2, alpha: 1), roughness: 0.5)
            entity.addChild(part([size.x + 0.0006, 0.0007, size.z + 0.0006], 0.0098, dark, at: [0, -0.001, 0]))
            entity.addChild(part([0.016, 0.006, 0.004], 0.0018, dark, at: [0, -0.001, -size.z / 2 + 0.0005]))
            shape = .generateBox(size: size)
        case .glassesCase:
            // A hard clamshell glasses case: black, a lighter seam around
            // the middle and a metal hinge strip along the back.
            let size: SIMD3<Float> = [0.06, 0.024, 0.03]
            entity = rounded(size, 0.011, materials.plastic(tint: UIColor(white: 0.08, alpha: 1), roughness: 0.25, clearcoat: 0.5))
            let seam = materials.plastic(tint: UIColor(white: 0.5, alpha: 1), roughness: 0.4)
            entity.addChild(part([size.x + 0.0006, 0.0006, size.z + 0.0006], 0.0112, seam, at: [0, 0, 0]))
            entity.addChild(part([0.04, 0.004, 0.002], 0.0008, materials.steel(tiling: 1), at: [0, 0, -size.z / 2 + 0.0004]))
            shape = .generateBox(size: size)
        case .camera:
            // A compact camera: dark body, lens barrel on the front with a
            // steel rim and black glass, a silver shutter button on top and
            // a cream grip patch on the right.
            let size: SIMD3<Float> = [0.04, 0.024, 0.014]
            entity = rounded(size, 0.004, materials.plastic(tint: UIColor(white: 0.24, alpha: 1), roughness: 0.5))
            let toFront = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // cylinder axis along z
            let rim = ModelEntity(mesh: .generateCylinder(height: 0.005, radius: 0.0078), materials: [materials.steel(tiling: 1)])
            rim.position = [-0.004, 0, size.z / 2 + 0.0025]
            rim.orientation = toFront
            entity.addChild(rim)
            let glass = ModelEntity(mesh: .generateCylinder(height: 0.0016, radius: 0.006), materials: [materials.plastic(tint: UIColor(white: 0.03, alpha: 1), roughness: 0.1, clearcoat: 1)])
            glass.position = [-0.004, 0, size.z / 2 + 0.0055]
            glass.orientation = toFront
            entity.addChild(glass)
            let shutter = ModelEntity(mesh: .generateCylinder(height: 0.0016, radius: 0.0026), materials: [materials.steel(tiling: 1)])
            shutter.position = [0.013, size.y / 2 + 0.0008, -0.002]
            entity.addChild(shutter)
            entity.addChild(part([0.0015, 0.018, 0.01], 0.0006, materials.plastic(tint: UIColor(red: 0.95, green: 0.92, blue: 0.84, alpha: 1), roughness: 0.7), at: [size.x / 2 + 0.0006, 0, 0.001]))
            shape = .generateBox(size: [size.x, size.y, 0.021]).offsetBy(translation: [0, 0, 0.0035])
        case .book:
            // A paperback: cream page block showing on three edges, a
            // tinted cover top and bottom, and a darker spine down the left.
            let size: SIMD3<Float> = [0.045, 0.012, 0.065]
            let tints = [
                UIColor(red: 0.80, green: 0.36, blue: 0.26, alpha: 1),   // terracotta
                UIColor(red: 0.16, green: 0.42, blue: 0.34, alpha: 1),   // forest
                UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)    // Ouest blue
            ]
            let tint = tints[variant % tints.count]
            entity = rounded([size.x - 0.001, size.y - 0.002, size.z - 0.001], 0.0004, materials.plastic(tint: UIColor(red: 0.96, green: 0.93, blue: 0.86, alpha: 1), roughness: 0.9))
            let cover = materials.plastic(tint: tint, roughness: 0.55)
            entity.addChild(part([size.x, 0.0012, size.z], 0.0004, cover, at: [0, size.y / 2 - 0.0006, 0]))
            entity.addChild(part([size.x, 0.0012, size.z], 0.0004, cover, at: [0, -size.y / 2 + 0.0006, 0]))
            entity.addChild(part([0.0025, size.y, size.z], 0.0006, materials.plastic(tint: tint.shaded(0.7), roughness: 0.55), at: [-size.x / 2 + 0.00125, 0, 0]))
            shape = .generateBox(size: size)
        case .umbrella:
            // A compact folded umbrella lying along x: navy fabric body,
            // a dark handle cap, a metal tip and a strap band round the
            // middle. The box collider keeps it from rolling.
            let onSide = simd_quatf(angle: -.pi / 2, axis: [0, 0, 1])
            entity = ModelEntity()
            func tube(_ height: Float, _ r: Float, _ material: PhysicallyBasedMaterial, at x: Float) -> ModelEntity {
                let piece = ModelEntity(mesh: .generateCylinder(height: height, radius: r), materials: [material])
                piece.position = [x, 0, 0]
                piece.orientation = onSide
                return piece
            }
            entity.addChild(tube(0.05, 0.009, materials.fabric(tint: UIColor(red: 0.10, green: 0.14, blue: 0.36, alpha: 1)), at: 0))
            entity.addChild(tube(0.012, 0.0095, materials.plastic(tint: UIColor(white: 0.12, alpha: 1), roughness: 0.5), at: -0.031))
            entity.addChild(tube(0.01, 0.003, materials.steel(tiling: 1), at: 0.03))
            entity.addChild(tube(0.008, 0.0097, materials.plastic(tint: UIColor(white: 0.3, alpha: 1), roughness: 0.8), at: 0.006))
            shape = .generateBox(size: [0.072, 0.019, 0.019])
        }
        entity.components.set(CollisionComponent(shapes: [shape]))
        entity.scale = SIMD3<Float>(repeating: kind == .trainers ? trainersScale : propScale)
        return entity
    }

    /// Props are modelled at real-world size and shown larger than life so
    /// they read at phone size; a dozen still fit in two layers. Trainers
    /// get a little more so a pair stays as long as a passport is tall.
    static let propScale: Float = 1.2
    static let trainersScale: Float = 1.3

    static func propPhysics() -> PhysicsMaterialResource {
        .generate(staticFriction: 1.0, dynamicFriction: 0.9, restitution: 0.22)
    }

    private static func shellPhysics() -> PhysicsMaterialResource {
        .generate(staticFriction: 1.0, dynamicFriction: 0.9, restitution: 0.1)
    }
}

// MARK: - Materials

/// The texture packs, loaded once per scene, and the tinted materials made
/// from them. Albedos are material properties, not UI colours, so they are
/// literals.
@available(iOS 18.0, *)
@MainActor
final class SuitcaseMaterials {

    private var textures: [String: TextureResource] = [:]
    private(set) var passportCover: TextureResource?
    private(set) var boardingPass: TextureResource?

    static func load(tripName: String) async -> SuitcaseMaterials {
        let materials = SuitcaseMaterials()
        let maps: [(String, TextureResource.Semantic)] = [
            ("Metal_Color", .color), ("Metal_Normal", .normal), ("Metal_Roughness", .raw),
            ("Fabric_Normal", .normal), ("Fabric_Roughness", .raw),
            ("Leather_Normal", .normal), ("Leather_Roughness", .raw),
            ("Plastic_Normal", .normal), ("Plastic_Roughness", .raw)
        ]
        for (name, semantic) in maps {
            guard let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Suitcase") else { continue }
            if let texture = try? await TextureResource(
                contentsOf: url, withName: name,
                options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll)
            ) {
                materials.textures[name] = texture
            }
        }
        materials.passportCover = try? await RealityStudio.colorTexture(PassportCoverArtwork(), size: CGSize(width: 256, height: 376))
        let name = tripName.trimmingCharacters(in: .whitespacesAndNewlines)
        materials.boardingPass = try? await RealityStudio.colorTexture(
            BoardingPassArtwork(tripName: name.isEmpty ? "Ouest" : name), size: CGSize(width: 448, height: 192)
        )
        return materials
    }

    private func make(
        tint: UIColor, color: String? = nil, normal: String? = nil, roughness: String? = nil,
        roughnessScale: Float, metallic: Float, tiling: Float, clearcoat: Float = 0
    ) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        if let color = color.flatMap({ textures[$0] }) {
            material.baseColor = .init(tint: tint, texture: .init(color))
        } else {
            material.baseColor = .init(tint: tint)
        }
        if let normal = normal.flatMap({ textures[$0] }) {
            material.normal = .init(texture: .init(normal))
        }
        if let roughness = roughness.flatMap({ textures[$0] }) {
            material.roughness = .init(scale: roughnessScale, texture: .init(roughness))
        } else {
            material.roughness = .init(floatLiteral: roughnessScale)
        }
        material.metallic = .init(floatLiteral: metallic)
        material.clearcoat = .init(floatLiteral: clearcoat)
        material.clearcoatRoughness = .init(floatLiteral: 0.3)
        material.textureCoordinateTransform = .init(scale: [tiling, tiling])
        return material
    }

    /// Brushed steel for the shell. Lit mostly by the studio image, so the
    /// tint runs light to keep the faces that see the dark floor from going
    /// grey.
    func steel(tiling: Float) -> PhysicallyBasedMaterial {
        make(
            tint: .white,
            color: "Metal_Color", normal: "Metal_Normal", roughness: "Metal_Roughness",
            roughnessScale: 0.8, metallic: 0.6, tiling: tiling, clearcoat: 0.2
        )
    }

    func fabric(tint: UIColor, tiling: Float = 3) -> PhysicallyBasedMaterial {
        make(tint: tint, normal: "Fabric_Normal", roughness: "Fabric_Roughness", roughnessScale: 1, metallic: 0, tiling: tiling)
    }

    func leather(tint: UIColor, tiling: Float) -> PhysicallyBasedMaterial {
        make(tint: tint, normal: "Leather_Normal", roughness: "Leather_Roughness", roughnessScale: 0.9, metallic: 0, tiling: tiling, clearcoat: 0.2)
    }

    func plastic(tint: UIColor, roughness: Float, tiling: Float = 3, clearcoat: Float = 0) -> PhysicallyBasedMaterial {
        make(tint: tint, normal: "Plastic_Normal", roughness: "Plastic_Roughness", roughnessScale: roughness, metallic: 0, tiling: tiling, clearcoat: clearcoat)
    }

    func cardboard() -> PhysicallyBasedMaterial {
        make(tint: UIColor(red: 0.80, green: 0.64, blue: 0.45, alpha: 1), roughnessScale: 0.95, metallic: 0, tiling: 1)
    }

    /// The case lining: dark navy weave.
    func lining() -> PhysicallyBasedMaterial {
        fabric(tint: UIColor(red: 0.13, green: 0.16, blue: 0.27, alpha: 1), tiling: 8)
    }
}

private extension UIColor {
    func shaded(_ factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * factor, green: g * factor, blue: b * factor, alpha: a)
    }
}

// MARK: - Baked artwork
//
// Rendered to textures, so sizes are texture pixels and colours are
// albedos rather than UI tokens. Both are deliberately fixed.

private struct PassportCoverArtwork: View {
    var body: some View {
        ZStack {
            Color(red: 0.10, green: 0.14, blue: 0.36)
            VStack(spacing: 22) {
                Text("OUEST")
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(9)
                Image(systemName: "globe.europe.africa.fill")
                    .font(.system(size: 96))
                Text("PASSPORT")
                    .font(.system(size: 26, weight: .bold))
                    .tracking(6)
            }
            .foregroundStyle(Color(red: 0.93, green: 0.78, blue: 0.42))
        }
    }
}

private struct BoardingPassArtwork: View {
    let tripName: String

    var body: some View {
        ZStack {
            Color(red: 0.97, green: 0.95, blue: 0.90)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .leading) {
                        Color(red: 0.15, green: 0.39, blue: 0.92)
                        Text("BOARDING PASS")
                            .font(.system(size: 20, weight: .bold))
                            .tracking(4)
                            .foregroundStyle(.white)
                            .padding(.leading, 18)
                    }
                    .frame(height: 44)
                    Spacer()
                    Text(tripName)
                        .font(.custom("Fraunces", size: 40))
                        .fontWeight(.bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Color(red: 0.08, green: 0.10, blue: 0.18))
                        .padding(.horizontal, 18)
                    Text("GATE 12   SEAT 14A")
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.08, green: 0.10, blue: 0.18).opacity(0.6))
                        .padding(.horizontal, 18)
                    Spacer()
                }
                // Barcode: a column of black bars of varying width.
                HStack(spacing: 3) {
                    ForEach(0..<22, id: \.self) { index in
                        Rectangle()
                            .fill(Color.black)
                            .frame(width: index % 3 == 0 ? 4 : 2)
                    }
                }
                .padding(.vertical, 24)
                .padding(.trailing, 18)
            }
        }
    }
}

private struct TagArtwork: View {
    let tripName: String

    var body: some View {
        ZStack {
            Color(red: 0.97, green: 0.95, blue: 0.90)
            VStack(spacing: 0) {
                ZStack {
                    Color(red: 0.15, green: 0.39, blue: 0.92)
                    Text("OUEST")
                        .font(.system(size: 22, weight: .bold))
                        .tracking(7)
                        .foregroundStyle(.white)
                }
                .frame(height: 64)
                Spacer()
                Text(tripName)
                    .font(.custom("Fraunces", size: 44))
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Color(red: 0.08, green: 0.10, blue: 0.18))
                    .padding(.horizontal, 18)
                Spacer()
                Rectangle()
                    .frame(width: 150, height: 2)
                    .opacity(0.25)
                    .padding(.bottom, 28)
            }
        }
    }
}

private struct StickerArtwork: View {
    let destination: String

    var body: some View {
        ZStack {
            Color.white
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(Color(red: 0.15, green: 0.39, blue: 0.92), lineWidth: 10)
                .padding(14)
            VStack(spacing: 10) {
                Image(systemName: "airplane.departure")
                    .font(.system(size: 54, weight: .semibold))
                Text(destination.uppercased())
                    .font(.system(size: 48, weight: .heavy))
                    .tracking(3)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            .foregroundStyle(Color(red: 0.11, green: 0.26, blue: 0.68))
        }
    }
}

private struct StickerMask: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 30, style: .continuous)
            .padding(14)
    }
}
