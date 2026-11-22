import RealityKit
import SwiftUI
import UIKit

/// Geometry and materials for the packing suitcase (iOS 18+). Prototype.
///
/// Everything is primitive or generated: rounded boxes for the shell and
/// lid, cylinders for the corner posts, a corrugated panel mesh for the
/// ribbed aluminium faces, and one primitive prop per `PackingCategory`.
/// Units are metres; the floor of the case is y = 0 and the camera is
/// framed so the case fills about 60% of the view width.
@available(iOS 18.0, *)
@MainActor
enum PackingSuitcaseScene {

    // Case dimensions.
    static let width: Float = 0.30
    static let depth: Float = 0.20
    static let height: Float = 0.085
    static let lidHeight: Float = 0.035
    static let wall: Float = 0.006
    static let floorThickness: Float = 0.006
    static let cornerRadius: Float = 0.009
    /// Lid hinge angle when fully open: past vertical, leaning back.
    static let lidOpenAngle: Float = -2.35
    /// Where props are released from.
    static let dropHeight: Float = 0.30
    static let gravity: SIMD3<Float> = [0, -3.2, 0]

    static func build(in content: inout RealityViewCameraContent, motion: SuitcaseMotion) async {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 30
        camera.camera.near = 0.05
        camera.camera.far = 3
        // Steep enough that the front wall hides little of the floor.
        let target: SIMD3<Float> = [0, 0.06, -0.025]
        camera.look(at: target, from: target + [0, 0.50, 0.42], relativeTo: nil)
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
        key.light.intensity = 1800
        key.shadow = DirectionalLightComponent.Shadow(maximumDistance: 1, depthBias: 1)
        key.look(at: .zero, from: [-0.35, 0.9, 0.55], relativeTo: nil)
        content.add(key)

        let root = Entity()
        var simulation = PhysicsSimulationComponent()
        simulation.gravity = gravity
        root.components.set(simulation)

        let base = buildBase()
        root.addChild(base)

        let lidPivot = Entity()
        lidPivot.position = [0, height, -depth / 2]
        lidPivot.addChild(buildLid())
        root.addChild(lidPivot)

        if let lightSource {
            receiveLight(root, from: lightSource)
        }
        content.add(root)

        motion.attach(root: root, lidPivot: lidPivot, lightSource: lightSource)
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

    private static func buildBase() -> Entity {
        let base = Entity()
        let metal = aluminium()
        let lining = lining()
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
        if let front = corrugatedPanel(width: w - 2 * cornerRadius, height: h - 0.012, ribs: 13) {
            front.position = [0, h / 2, d / 2]
            base.addChild(front)
        }
        if let right = corrugatedPanel(width: d - 2 * cornerRadius, height: h - 0.012, ribs: 9) {
            right.position = [w / 2, h / 2, 0]
            right.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            base.addChild(right)
        }
        if let left = corrugatedPanel(width: d - 2 * cornerRadius, height: h - 0.012, ribs: 9) {
            left.position = [-w / 2, h / 2, 0]
            left.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
            base.addChild(left)
        }
        return base
    }

    /// The lid in its hinge frame: origin on the hinge, +z toward the
    /// front edge, +y up when closed.
    private static func buildLid() -> Entity {
        let lid = Entity()
        let metal = aluminium()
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
        slab([w - 2 * t, 0.0008, d - 2 * t], at: [0, lh - t - 0.0004, d / 2], lining())

        if let top = corrugatedPanel(width: w - 2 * cornerRadius, height: d - 2 * cornerRadius, ribs: 13) {
            top.position = [0, lh, d / 2]
            top.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            lid.addChild(top)
        }
        return lid
    }

    /// A panel in the XY plane facing +Z whose surface rises and falls in
    /// `ribs` cosine ridges across its width. The ridges stand proud of the
    /// face it is laid on.
    private static func corrugatedPanel(width: Float, height: Float, ribs: Int, relief: Float = 0.0022) -> ModelEntity? {
        let columns = ribs * 10
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let frequency = 2 * Float.pi * Float(ribs) / width

        for column in 0...columns {
            let u = Float(column) / Float(columns)
            let x = (u - 0.5) * width
            let phase = frequency * (x + width / 2)
            let z = relief * 0.5 * (1 + cos(phase))
            let slope = -relief * 0.5 * sin(phase) * frequency
            let normal = simd_normalize(SIMD3<Float>(-slope, 0, 1))
            for y in [-height / 2, height / 2] {
                positions.append([x, y, z])
                normals.append(normal)
            }
        }
        for column in 0..<columns {
            let a = UInt32(column * 2), b = a + 1, c = a + 2, d = a + 3
            indices += [a, c, b, b, c, d]
        }

        var descriptor = MeshDescriptor(name: "corrugated")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [aluminium(roughness: 0.26)])
    }

    // MARK: Props

    /// One primitive per category, sized to pile a dozen or two into the
    /// case. Colours are albedos, not UI tokens, so they are literals.
    static func prop(for category: PackingCategory) -> ModelEntity {
        let mesh: MeshResource
        let shape: ShapeResource
        let material: PhysicallyBasedMaterial
        switch category {
        case .essentials:
            // A bottle.
            mesh = .generateCylinder(height: 0.058, radius: 0.016)
            shape = .generateConvex(from: mesh)
            material = matte(UIColor(red: 0.16, green: 0.60, blue: 0.62, alpha: 1), roughness: 0.3, clearcoat: 0.5)
        case .clothing:
            // Rolled clothes: a capsule built from a cylinder and two caps.
            let radius: Float = 0.018, length: Float = 0.034
            mesh = .generateCylinder(height: length, radius: radius)
            shape = .generateCapsule(height: length + 2 * radius, radius: radius)
            material = matte(UIColor(red: 0.93, green: 0.47, blue: 0.42, alpha: 1), roughness: 0.9)
            let entity = ModelEntity(mesh: mesh, materials: [material])
            for end: Float in [-1, 1] {
                let cap = ModelEntity(mesh: .generateSphere(radius: radius), materials: [material])
                cap.position = [0, end * length / 2, 0]
                entity.addChild(cap)
            }
            entity.components.set(CollisionComponent(shapes: [shape]))
            return entity
        case .toiletries:
            mesh = .generateSphere(radius: 0.021)
            shape = .generateSphere(radius: 0.021)
            material = matte(UIColor(red: 0.60, green: 0.86, blue: 0.74, alpha: 1), roughness: 0.35, clearcoat: 0.6)
        case .tech:
            // A power bank.
            let size: SIMD3<Float> = [0.056, 0.017, 0.034]
            mesh = .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0.003)
            shape = .generateBox(size: size)
            material = matte(UIColor(red: 0.20, green: 0.21, blue: 0.25, alpha: 1), roughness: 0.4, clearcoat: 0.3)
        case .documents:
            // A passport.
            let size: SIMD3<Float> = [0.044, 0.009, 0.062]
            mesh = .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0.002)
            shape = .generateBox(size: size)
            material = matte(UIColor(red: 0.48, green: 0.13, blue: 0.19, alpha: 1), roughness: 0.6)
        case .other:
            let size: SIMD3<Float> = [0.038, 0.038, 0.038]
            mesh = .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: 0.0025)
            shape = .generateBox(size: size)
            material = matte(UIColor(red: 0.85, green: 0.70, blue: 0.48, alpha: 1), roughness: 0.85)
        }
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.components.set(CollisionComponent(shapes: [shape]))
        return entity
    }

    static func propPhysics() -> PhysicsMaterialResource {
        .generate(staticFriction: 0.8, dynamicFriction: 0.7, restitution: 0.32)
    }

    private static func shellPhysics() -> PhysicsMaterialResource {
        .generate(staticFriction: 0.8, dynamicFriction: 0.7, restitution: 0.2)
    }

    // MARK: Materials

    /// Brushed rather than polished: a little diffuse so the faces that
    /// reflect the dark studio floor still read as light metal.
    private static func aluminium(roughness: Float = 0.45) -> PhysicallyBasedMaterial {
        var material = RealityStudio.metal(UIColor(red: 0.86, green: 0.87, blue: 0.89, alpha: 1), roughness: roughness, clearcoat: 0.1)
        material.metallic = .init(floatLiteral: 0.85)
        return material
    }

    private static func lining() -> PhysicallyBasedMaterial {
        matte(UIColor(red: 0.12, green: 0.15, blue: 0.24, alpha: 1), roughness: 0.95)
    }

    private static func matte(_ color: UIColor, roughness: Float, clearcoat: Float = 0) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.metallic = .init(floatLiteral: 0)
        material.roughness = .init(floatLiteral: roughness)
        material.clearcoat = .init(floatLiteral: clearcoat)
        material.clearcoatRoughness = .init(floatLiteral: 0.25)
        return material
    }
}
