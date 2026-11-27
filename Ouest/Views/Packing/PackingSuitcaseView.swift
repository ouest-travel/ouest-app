import RealityKit
import SwiftUI

/// The packing list's 3D suitcase (iOS 18+). Prototype.
///
/// An open brushed-steel case with a luggage tag carrying the trip's name
/// and a destination sticker on the lid. Ticking an item drops a prop for
/// its category into the case; it lands under physics and settles on
/// whatever is already there. Unticking pops that prop back out and fades
/// it. When everything is packed the lid swings shut with a success haptic.
/// Items already packed on first load pour in as a quick staggered drop.
/// Reduce Motion: props appear in a tidy grid, the lid snaps, no physics.
@available(iOS 18.0, *)
struct PackingSuitcaseView: View {

    let items: [PackingItem]
    let tripName: String
    let destination: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = SuitcaseMotion()

    /// What the scene reacts to: the packed items (title and category pick
    /// the prop), and whether the list is complete.
    private struct Snapshot: Equatable {
        var packed: [UUID: PackedItem]
        var isEverythingPacked: Bool
    }

    private var snapshot: Snapshot {
        var packed: [UUID: PackedItem] = [:]
        for item in items where item.isPacked {
            packed[item.id] = PackedItem(title: item.title, category: item.category)
        }
        return Snapshot(packed: packed, isEverythingPacked: !items.isEmpty && packed.count == items.count)
    }

    var body: some View {
        RealityView { content in
            motion.reduceMotion = reduceMotion
            await PackingSuitcaseScene.build(in: &content, tripName: tripName, destination: destination, motion: motion)
        } placeholder: {
            Color.clear
        }
        .onChange(of: snapshot, initial: true) { _, snapshot in
            motion.sync(packed: snapshot.packed, isEverythingPacked: snapshot.isEverythingPacked)
        }
        .onChange(of: reduceMotion, initial: true) { _, newValue in
            motion.reduceMotion = newValue
        }
        .accessibilityHidden(true)
    }
}

/// The parts of a packed item the scene needs to pick its prop.
struct PackedItem: Equatable {
    let title: String
    let category: PackingCategory
}

// MARK: - Motion

/// Owns the props and the lid. Adds and removals arrive from `sync`; the
/// per-frame `tick` releases queued drops, runs the exit animation for
/// removed props, freezes bodies that have come to rest so the live-body
/// count stays bounded, and springs the lid between open and closed.
@available(iOS 18.0, *)
@MainActor
final class SuitcaseMotion {

    var reduceMotion = false
    var subscription: EventSubscription?

    private var root: Entity?
    private var lidPivot: Entity?
    private var lightSource: Entity?
    private var materials: SuitcaseMaterials?

    private struct Prop {
        let entity: ModelEntity
        let born: Float
        var lastPosition: SIMD3<Float>
        var restFrames = 0
        var frozen = false
        var simulated: Bool
    }

    private struct Leaving {
        let entity: Entity
        var velocity: SIMD3<Float>
        let spin: simd_quatf
        var age: Float = 0
    }

    private struct Queued {
        let id: UUID
        let item: PackedItem
        let releaseAt: Float
    }

    private var props: [UUID: Prop] = [:]
    private var leaving: [Leaving] = []
    private var queued: [Queued] = []
    /// Applied once the scene exists; the first sync usually beats it.
    private var pendingSync: (packed: [UUID: PackedItem], isEverythingPacked: Bool)?
    private var variants = 0

    private var isEverythingPacked = false
    private var lidOpenness: Float = 1
    private var lidVelocity: Float = 0
    private var lidClosed = false
    private var lastChange: Float = -10
    private var time: Float = 0

    /// Bodies RealityKit is still integrating. Beyond this the oldest resting
    /// prop is frozen.
    private static let maxLiveBodies = 24
    private static let restFramesToFreeze = 40
    private static let exitDuration: Float = 0.45
    /// Gap between drops when several arrive at once (the first-load pour).
    private static let pourInterval: Float = 0.06

    #if DEBUG
    private var frameSamples = 0
    private var frameTotal: Float = 0
    private var frameWorst: Float = 0
    #endif

    func attach(root: Entity, lidPivot: Entity, lightSource: Entity?, materials: SuitcaseMaterials) {
        self.root = root
        self.lidPivot = lidPivot
        self.lightSource = lightSource
        self.materials = materials
        applyLid()
        if let pendingSync {
            self.pendingSync = nil
            sync(packed: pendingSync.packed, isEverythingPacked: pendingSync.isEverythingPacked)
        }
    }

    /// Diffs the packed set against the props in the case (and the queue).
    func sync(packed: [UUID: PackedItem], isEverythingPacked: Bool) {
        guard root != nil else {
            pendingSync = (packed, isEverythingPacked)
            return
        }
        for id in props.keys where packed[id] == nil {
            remove(id)
        }
        queued.removeAll { packed[$0.id] == nil }

        var added = 0
        for (id, item) in packed.sorted(by: { $0.key.uuidString < $1.key.uuidString })
        where props[id] == nil && !queued.contains(where: { $0.id == id }) {
            if reduceMotion {
                add(id, item: item, inPlace: true)
            } else {
                queued.append(Queued(id: id, item: item, releaseAt: time + Float(added) * Self.pourInterval))
            }
            added += 1
        }
        if reduceMotion { repack() }
        if self.isEverythingPacked != isEverythingPacked {
            self.isEverythingPacked = isEverythingPacked
            lastChange = time
        }
    }

    // MARK: Adds and removals

    private func add(_ id: UUID, item: PackedItem, inPlace: Bool) {
        guard let root, let materials else { return }
        let kind = PackingSuitcaseScene.Prop.matching(title: item.title, category: item.category)
        let entity = PackingSuitcaseScene.prop(for: kind, variant: variants, materials: materials)
        variants += 1
        if let lightSource {
            PackingSuitcaseScene.receiveLight(entity, from: lightSource)
        }

        if inPlace {
            entity.position = slot(props.count)
            entity.orientation = simd_quatf(angle: Float(props.count % 5) * 0.4 - 0.8, axis: [0, 1, 0])
        } else {
            // Released above a random spot across the whole floor with a
            // little drift and tumble, so a dozen props spread into one or
            // two layers rather than heaping up under the lid.
            let w = PackingSuitcaseScene.width, d = PackingSuitcaseScene.depth
            // Kept off the front strip, where the near wall would hide them.
            let x = Float.random(in: -w * 0.36 ... w * 0.36)
            let z = Float.random(in: -d * 0.32 ... d * 0.20)
            entity.position = [x, PackingSuitcaseScene.dropHeight, z]
            // Trainers keep their toes toward the camera so they read as shoes.
            let yaw: Float = kind == .trainers ? 0.35 : .pi
            let tumble: Float = kind == .trainers ? 1.2 : 3
            entity.orientation = simd_quatf(angle: Float.random(in: -yaw ... yaw), axis: [0, 1, 0])
                * simd_quatf(angle: Float.random(in: -0.25...0.25), axis: [1, 0, 0])
            entity.components.set(PhysicsMotionComponent(
                linearVelocity: [Float.random(in: -0.08...0.08), 0, Float.random(in: -0.06...0.06)],
                angularVelocity: SIMD3<Float>.random(in: -tumble...tumble)
            ))
            var body = PhysicsBodyComponent(
                massProperties: .init(mass: 0.12),
                material: PackingSuitcaseScene.propPhysics(),
                mode: .dynamic
            )
            // Spin bleeds off quickly so props settle flat instead of
            // teetering up on an end.
            body.angularDamping = 4
            entity.components.set(body)
        }
        root.addChild(entity)
        props[id] = Prop(entity: entity, born: time, lastPosition: entity.position, simulated: !inPlace)
        lastChange = time
    }

    private func remove(_ id: UUID) {
        guard let prop = props.removeValue(forKey: id) else { return }
        let entity = prop.entity
        entity.components.remove(PhysicsBodyComponent.self)
        entity.components.remove(CollisionComponent.self)
        entity.components.remove(PhysicsMotionComponent.self)
        entity.components.set(OpacityComponent(opacity: 1))
        let velocity: SIMD3<Float> = reduceMotion ? .zero : [Float.random(in: -0.12...0.12), 0.95, Float.random(in: -0.05...0.05)]
        let spin = simd_quatf(angle: reduceMotion ? 0 : 0.14, axis: simd_normalize(SIMD3<Float>.random(in: -1...1)))
        leaving.append(Leaving(entity: entity, velocity: velocity, spin: spin))
        lastChange = time

        // Whatever was resting on it should settle again.
        if !reduceMotion {
            for key in props.keys where props[key]!.frozen {
                setFrozen(&props[key]!, false)
            }
        }
    }

    /// Under Reduce Motion the props live in a grid; closing the gaps after
    /// a removal keeps it tidy.
    private func repack() {
        let ordered = props.keys.sorted { props[$0]!.born < props[$1]!.born }
        for (index, key) in ordered.enumerated() where !props[key]!.simulated {
            props[key]!.entity.position = slot(index)
        }
    }

    /// A deterministic resting spot for props that appear without physics.
    private func slot(_ index: Int) -> SIMD3<Float> {
        let columns = 4, rows = 2
        let perLayer = columns * rows
        let layer = index / perLayer
        let column = index % columns
        let row = (index / columns) % rows
        let w = PackingSuitcaseScene.width - 2 * PackingSuitcaseScene.wall - 0.08
        let d = PackingSuitcaseScene.depth - 2 * PackingSuitcaseScene.wall - 0.09
        let x = (Float(column) / Float(columns - 1) - 0.5) * w
        let z = (Float(row) / Float(rows - 1) - 0.5) * d
        return [x, 0.024 + Float(layer) * 0.045, z]
    }

    // MARK: Per frame

    func tick(_ deltaTime: TimeInterval) {
        let dt = Float(min(deltaTime, 1.0 / 30.0))
        time += dt
        #if DEBUG
        sampleFrame(Float(deltaTime))
        #endif

        releaseQueued()
        advanceLeaving(dt)
        settleProps()
        advanceLid(dt)
    }

    private func releaseQueued() {
        guard !queued.isEmpty else { return }
        let due = queued.filter { $0.releaseAt <= time }
        guard !due.isEmpty else { return }
        queued.removeAll { $0.releaseAt <= time }
        for queued in due {
            add(queued.id, item: queued.item, inPlace: reduceMotion)
        }
    }

    private func advanceLeaving(_ dt: Float) {
        guard !leaving.isEmpty else { return }
        var kept: [Leaving] = []
        for var item in leaving {
            item.age += dt
            let progress = min(item.age / Self.exitDuration, 1)
            if reduceMotion {
                item.entity.components.set(OpacityComponent(opacity: 1 - progress))
            } else {
                item.velocity += PackingSuitcaseScene.gravity * dt * 0.6
                item.entity.position += item.velocity * dt
                item.entity.orientation = item.spin * item.entity.orientation
                item.entity.components.set(OpacityComponent(opacity: 1 - progress * progress))
                item.entity.scale = SIMD3<Float>(repeating: 1 - 0.3 * progress)
            }
            if progress >= 1 {
                item.entity.removeFromParent()
            } else {
                kept.append(item)
            }
        }
        leaving = kept
    }

    /// Freezes bodies that have stopped moving, and caps the number still
    /// simulated by freezing the oldest ones first.
    private func settleProps() {
        var live = 0
        for key in props.keys {
            guard props[key]!.simulated, !props[key]!.frozen else { continue }
            let position = props[key]!.entity.position
            let moved = simd_distance(position, props[key]!.lastPosition)
            props[key]!.lastPosition = position
            props[key]!.restFrames = moved < 0.0004 ? props[key]!.restFrames + 1 : 0
            if props[key]!.restFrames >= Self.restFramesToFreeze {
                setFrozen(&props[key]!, true)
            } else {
                live += 1
            }
        }
        if live > Self.maxLiveBodies {
            let oldest = props.keys
                .filter { props[$0]!.simulated && !props[$0]!.frozen }
                .sorted { props[$0]!.born < props[$1]!.born }
                .prefix(live - Self.maxLiveBodies)
            for key in oldest { setFrozen(&props[key]!, true) }
        }
    }

    private func setFrozen(_ prop: inout Prop, _ frozen: Bool) {
        guard var body = prop.entity.components[PhysicsBodyComponent.self] else { return }
        body.mode = frozen ? .static : .dynamic
        prop.entity.components.set(body)
        if !frozen {
            prop.entity.components.set(PhysicsMotionComponent())
        }
        prop.frozen = frozen
        prop.restFrames = 0
    }

    private var propsAtRest: Bool {
        queued.isEmpty && props.values.allSatisfy { !$0.simulated || $0.frozen || $0.restFrames > 8 }
    }

    private func advanceLid(_ dt: Float) {
        // Close once the last prop has landed; open again the moment the
        // list stops being complete.
        let settled = time - lastChange > 0.7 && propsAtRest || time - lastChange > 2.2
        let target: Float = isEverythingPacked && settled ? 0 : 1

        if reduceMotion {
            lidOpenness = target
            lidVelocity = 0
        } else {
            let closing = target < lidOpenness
            lidVelocity += ((closing ? 34 : 26) * (target - lidOpenness) - 6.5 * lidVelocity) * dt
            lidOpenness += lidVelocity * dt
            if lidOpenness < 0 {
                lidOpenness = 0
                lidVelocity *= -0.18
            } else if lidOpenness > 1 {
                lidOpenness = 1
                lidVelocity *= -0.25
            }
        }

        if lidOpenness < 0.02, !lidClosed {
            lidClosed = true
            HapticFeedback.success()
        } else if lidOpenness > 0.3, lidClosed {
            lidClosed = false
        }
        applyLid()
        tuckTallProps()
    }

    /// A prop that landed on end on top of the pile can stand taller than
    /// the shut lid. The case is opaque, so while the lid is nearly shut
    /// anything that high is simply hidden, and shown again as it opens.
    private func tuckTallProps() {
        let hide = lidOpenness < 0.3
        for prop in props.values where prop.simulated {
            let tall = prop.entity.position.y > Self.lidClearance
            prop.entity.components.set(OpacityComponent(opacity: hide && tall ? 0 : 1))
        }
    }

    /// Centre height above which a prop's top can reach the lid lining.
    private static let lidClearance: Float = 0.10

    private func applyLid() {
        lidPivot?.orientation = simd_quatf(angle: lidOpenness * PackingSuitcaseScene.lidOpenAngle, axis: [1, 0, 0])
    }

    #if DEBUG
    /// Frame-time summary every few seconds, for judging the prototype.
    private func sampleFrame(_ dt: Float) {
        frameSamples += 1
        frameTotal += dt
        frameWorst = max(frameWorst, dt)
        if frameTotal >= 4 {
            let average = frameTotal / Float(frameSamples)
            let live = props.values.filter { $0.simulated && !$0.frozen }.count
            print(String(format: "suitcase: %.1f fps avg, worst frame %.1f ms, %d props (%d live)", 1 / average, frameWorst * 1000, props.count, live))
            frameSamples = 0
            frameTotal = 0
            frameWorst = 0
        }
    }
    #endif
}

// MARK: - Preview

@available(iOS 18.0, *)
#Preview("Suitcase") {
    struct Harness: View {
        @State private var items: [PackingItem] = PackingItem.starterItems.enumerated().map { index, starter in
            PackingItem(
                id: UUID(), tripId: UUID(), title: starter.title, category: starter.category,
                assignedTo: nil, isPacked: index % 3 == 0, createdBy: UUID(), createdAt: nil, updatedAt: nil
            )
        }

        var body: some View {
            VStack {
                PackingSuitcaseView(items: items, tripName: "Girls' trip", destination: "Paris, France")
                    .frame(height: 220)
                    .background(OuestTheme.Colors.surface)
                List($items) { $item in
                    Toggle(item.title, isOn: $item.isPacked)
                }
            }
        }
    }
    return Harness()
}
