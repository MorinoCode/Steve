import SceneKit
import SteveCore
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Pixar-style colors and options for the full-body 3D Steve character.
internal enum SteveCharacterLook {
    static func usesGlasses(_ config: AvatarConfig) -> Bool {
        config.hasAccessory(.roundGlasses)
    }

    static func usesTurtleneck(_ config: AvatarConfig) -> Bool {
        config.hasAccessory(.turtleneck)
    }

    /// Black turtleneck when the accessory is on, deep blue crew-neck sweater
    /// when it is off, so toggling the accessory changes the look clearly.
    static func sweaterColor(turtleneck: Bool) -> RGBAColor {
        if turtleneck {
            return RGBAColor(red: 0.055, green: 0.055, blue: 0.075)
        }
        return RGBAColor(red: 0.11, green: 0.16, blue: 0.30)
    }

    static func surfaceRoughness(for config: AvatarConfig) -> Double {
        switch config.material {
        case .matte: return 0.72
        case .glossy: return 0.54
        case .metallic: return 0.42
        case .glass: return 0.34
        }
    }
}

// MARK: - Platform helpers

private func v3(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 {
    #if os(iOS)
    return SCNVector3(Float(x), Float(y), Float(z))
    #else
    return SCNVector3(x, y, z)
    #endif
}

private func platformColor(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Any {
    #if os(iOS)
    return UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    #else
    return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    #endif
}

private func makeMaterial(
    _ r: Double,
    _ g: Double,
    _ b: Double,
    roughness: Double = 0.65,
    metalness: Double = 0,
    transparency: Double = 1
) -> SCNMaterial {
    let material = SCNMaterial()
    material.lightingModel = .physicallyBased
    material.diffuse.contents = platformColor(r, g, b)
    material.roughness.contents = NSNumber(value: roughness)
    material.metalness.contents = NSNumber(value: metalness)
    material.transparency = CGFloat(transparency)
    if transparency < 1 {
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
    }
    return material
}

private func sphereGeometry(radius: CGFloat, material: SCNMaterial) -> SCNSphere {
    let sphere = SCNSphere(radius: radius)
    sphere.segmentCount = 48
    sphere.materials = [material]
    return sphere
}

private func capsuleGeometry(radius: CGFloat, height: CGFloat, material: SCNMaterial) -> SCNCapsule {
    let capsule = SCNCapsule(capRadius: radius, height: height)
    capsule.radialSegmentCount = 40
    capsule.capSegmentCount = 20
    capsule.heightSegmentCount = 6
    capsule.materials = [material]
    return capsule
}

private func cylinderGeometry(radius: CGFloat, height: CGFloat, material: SCNMaterial) -> SCNCylinder {
    let cylinder = SCNCylinder(radius: radius, height: height)
    cylinder.radialSegmentCount = 40
    cylinder.materials = [material]
    return cylinder
}

private func torusGeometry(ringRadius: CGFloat, pipeRadius: CGFloat, material: SCNMaterial) -> SCNTorus {
    let torus = SCNTorus(ringRadius: ringRadius, pipeRadius: pipeRadius)
    torus.ringSegmentCount = 56
    torus.pipeSegmentCount = 20
    torus.materials = [material]
    return torus
}

private func boxGeometry(
    width: CGFloat,
    height: CGFloat,
    length: CGFloat,
    chamfer: CGFloat,
    material: SCNMaterial
) -> SCNBox {
    let box = SCNBox(width: width, height: height, length: length, chamferRadius: chamfer)
    box.chamferSegmentCount = 24
    box.materials = [material]
    return box
}

@discardableResult
private func place(
    _ node: SCNNode,
    in parent: SCNNode,
    at position: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 0, 0),
    scale: (x: CGFloat, y: CGFloat, z: CGFloat) = (1, 1, 1),
    euler: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 0, 0)
) -> SCNNode {
    node.position = v3(position.x, position.y, position.z)
    node.scale = v3(scale.x, scale.y, scale.z)
    node.eulerAngles = v3(euler.x, euler.y, euler.z)
    parent.addChildNode(node)
    return node
}

// MARK: - Scene controller

/// Builds and animates the full-body Pixar-style Steve character in SceneKit.
/// All parts are rounded primitives with soft studio lights: big expressive
/// head, round glasses, swept gray hair, short beard, black turtleneck, jeans,
/// sneakers, arms with hands and fingers, and legs with feet.
@MainActor
final class SteveCharacterSceneController {
    let scene = SCNScene()
    let cameraNode = SCNNode()

    // Internal so tests can check accessory visibility.
    let glassesNode = SCNNode()
    let collarNode = SCNNode()
    let crewCollarNode = SCNNode()

    private let ambientNode = SCNNode()
    private let keyNode = SCNNode()
    private let fillNode = SCNNode()
    private let rimNode = SCNNode()

    private let characterRoot = SCNNode()
    private let upperBody = SCNNode()
    private let headPivot = SCNNode()
    private let headNode = SCNNode()
    private let leftEye = SCNNode()
    private let rightEye = SCNNode()
    private let leftBrow = SCNNode()
    private let rightBrow = SCNNode()
    private let smileNode = SCNNode()
    private let openMouthNode = SCNNode()
    private let leftShoulder = SCNNode()
    private let rightShoulder = SCNNode()
    private let leftElbow = SCNNode()
    private let rightElbow = SCNNode()
    private let leftHip = SCNNode()
    private let rightHip = SCNNode()
    private let leftKnee = SCNNode()
    private let rightKnee = SCNNode()

    private let sweaterMaterial = makeMaterial(0.055, 0.055, 0.075, roughness: 0.9)
    private let crewCollarMaterial = makeMaterial(0.16, 0.22, 0.38, roughness: 0.85)
    private let skinMaterial = makeMaterial(0.96, 0.76, 0.62, roughness: 0.55)
    private let denimMaterial = makeMaterial(0.16, 0.27, 0.50, roughness: 0.82)
    private let denimCuffMaterial = makeMaterial(0.23, 0.35, 0.60, roughness: 0.82)
    private let beltMaterial = makeMaterial(0.22, 0.13, 0.08, roughness: 0.6)
    private let buckleMaterial = makeMaterial(0.80, 0.80, 0.84, roughness: 0.25, metalness: 0.85)
    private let sneakerMaterial = makeMaterial(0.97, 0.96, 0.93, roughness: 0.55)
    private let soleMaterial = makeMaterial(0.78, 0.78, 0.82, roughness: 0.7)
    private let hairMaterial = makeMaterial(0.21, 0.20, 0.20, roughness: 0.78)
    private let hairGrayMaterial = makeMaterial(0.42, 0.42, 0.44, roughness: 0.8)
    private let beardMaterial = makeMaterial(0.34, 0.31, 0.29, roughness: 0.88)
    private let frameMaterial = makeMaterial(0.07, 0.07, 0.09, roughness: 0.25, metalness: 0.75)
    private let lensGlintMaterial = makeMaterial(0.88, 0.95, 1.0, roughness: 0.08, transparency: 0.6)
    private let eyeWhiteMaterial = makeMaterial(0.99, 0.98, 0.95, roughness: 0.12)
    private let irisMaterial = makeMaterial(0.20, 0.44, 0.74, roughness: 0.10)
    private let pupilMaterial = makeMaterial(0.03, 0.03, 0.04, roughness: 0.10)
    private let glintMaterial = makeMaterial(1, 1, 1, roughness: 0.04)
    private let mouthMaterial = makeMaterial(0.32, 0.12, 0.12, roughness: 0.5)
    private let tongueMaterial = makeMaterial(0.86, 0.40, 0.42, roughness: 0.45)
    private let blushMaterial = makeMaterial(0.96, 0.62, 0.54, roughness: 0.6, transparency: 0.30)
    private let noseMaterial = makeMaterial(0.93, 0.68, 0.54, roughness: 0.5)
    private let innerEarMaterial = makeMaterial(0.87, 0.62, 0.50, roughness: 0.6)

    private var appliedConfig: AvatarConfig?
    private(set) var isLoaded = false

    init() {
        setupCameraAndLights()
        buildCharacter()
        scene.rootNode.addChildNode(characterRoot)
        isLoaded = true
    }

    // MARK: Camera and lights

    private func setupCameraAndLights() {
        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 40
        cameraNode.camera = camera
        cameraNode.position = v3(0, 0.24, 8.0)
        scene.rootNode.addChildNode(cameraNode)

        ambientNode.light = SCNLight()
        ambientNode.light?.type = .ambient
        ambientNode.light?.color = platformColor(1, 1, 1)
        ambientNode.light?.intensity = 280
        scene.rootNode.addChildNode(ambientNode)

        keyNode.light = SCNLight()
        keyNode.light?.type = .directional
        keyNode.light?.color = platformColor(1, 0.95, 0.88)
        keyNode.light?.intensity = 780
        keyNode.eulerAngles = v3(-0.42, -0.55, 0)
        scene.rootNode.addChildNode(keyNode)

        fillNode.light = SCNLight()
        fillNode.light?.type = .directional
        fillNode.light?.color = platformColor(0.72, 0.82, 1.0)
        fillNode.light?.intensity = 320
        fillNode.eulerAngles = v3(-0.12, 0.7, 0)
        scene.rootNode.addChildNode(fillNode)

        rimNode.light = SCNLight()
        rimNode.light?.type = .directional
        rimNode.light?.color = platformColor(0.65, 0.42, 0.95)
        rimNode.light?.intensity = 480
        rimNode.eulerAngles = v3(0.22, 2.55, 0)
        scene.rootNode.addChildNode(rimNode)
    }

    // MARK: Character construction

    private func buildCharacter() {
        buildLowerBody()
        buildTorso()
        buildArms()
        buildHead()
    }

    private func buildLowerBody() {
        // Pelvis and belt.
        let pelvis = SCNNode(geometry: boxGeometry(
            width: 0.78, height: 0.36, length: 0.46, chamfer: 0.14, material: denimMaterial
        ))
        place(pelvis, in: characterRoot, at: (0, -0.24, 0))

        let belt = SCNNode(geometry: boxGeometry(
            width: 0.82, height: 0.11, length: 0.49, chamfer: 0.045, material: beltMaterial
        ))
        place(belt, in: characterRoot, at: (0, -0.055, 0))

        let buckle = SCNNode(geometry: boxGeometry(
            width: 0.13, height: 0.10, length: 0.05, chamfer: 0.02, material: buckleMaterial
        ))
        place(buckle, in: characterRoot, at: (0, -0.055, 0.25))

        // Legs, jeans, and sneakers.
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let hip = side < 0 ? leftHip : rightHip
            let knee = side < 0 ? leftKnee : rightKnee

            place(hip, in: characterRoot, at: (sideValue * 0.22, -0.20, 0))

            let thigh = SCNNode(geometry: capsuleGeometry(radius: 0.20, height: 0.68, material: denimMaterial))
            place(thigh, in: hip, at: (0, -0.31, 0))

            place(knee, in: hip, at: (0, -0.60, 0))

            let shin = SCNNode(geometry: capsuleGeometry(radius: 0.17, height: 0.58, material: denimMaterial))
            place(shin, in: knee, at: (0, -0.27, 0))

            let cuff = SCNNode(geometry: cylinderGeometry(radius: 0.185, height: 0.10, material: denimCuffMaterial))
            place(cuff, in: knee, at: (0, -0.50, 0))

            let shoe = SCNNode(geometry: boxGeometry(
                width: 0.36, height: 0.26, length: 0.64, chamfer: 0.12, material: sneakerMaterial
            ))
            place(shoe, in: knee, at: (0, -0.60, 0.12))

            let toe = SCNNode(geometry: sphereGeometry(radius: 0.15, material: sneakerMaterial))
            place(toe, in: shoe, at: (0, -0.03, 0.23), scale: (1.12, 0.66, 0.85))

            let sole = SCNNode(geometry: boxGeometry(
                width: 0.39, height: 0.09, length: 0.69, chamfer: 0.04, material: soleMaterial
            ))
            place(sole, in: shoe, at: (0, -0.135, 0.01))

            let laceA = SCNNode(geometry: boxGeometry(
                width: 0.17, height: 0.035, length: 0.07, chamfer: 0.017, material: soleMaterial
            ))
            place(laceA, in: shoe, at: (0, 0.115, 0.14))
            let laceB = SCNNode(geometry: boxGeometry(
                width: 0.17, height: 0.035, length: 0.07, chamfer: 0.017, material: soleMaterial
            ))
            place(laceB, in: shoe, at: (0, 0.125, 0.03))
        }
    }

    private func buildTorso() {
        place(upperBody, in: characterRoot)

        // Chunky rounded sweater body.
        let torso = SCNNode(geometry: sphereGeometry(radius: 0.42, material: sweaterMaterial))
        place(torso, in: upperBody, at: (0, 0.36, 0), scale: (1.07, 1.14, 0.74))

        // Ribbed hem above the belt.
        let hem = SCNNode(geometry: cylinderGeometry(radius: 0.40, height: 0.12, material: sweaterMaterial))
        place(hem, in: upperBody, at: (0, 0.0, 0), scale: (1.0, 1.0, 0.72))

        // Neck.
        let neck = SCNNode(geometry: cylinderGeometry(radius: 0.155, height: 0.30, material: skinMaterial))
        place(neck, in: upperBody, at: (0, 0.90, 0))

        // Turtleneck roll collar.
        let collar = SCNNode(geometry: cylinderGeometry(radius: 0.222, height: 0.18, material: sweaterMaterial))
        place(collar, in: collarNode, at: (0, 0.855, 0))
        let collarRoll = SCNNode(geometry: torusGeometry(ringRadius: 0.195, pipeRadius: 0.052, material: sweaterMaterial))
        place(collarRoll, in: collarNode, at: (0, 0.94, 0))
        upperBody.addChildNode(collarNode)

        // Crew-neck ring shown when the turtleneck is off.
        let crewRing = SCNNode(geometry: torusGeometry(ringRadius: 0.20, pipeRadius: 0.042, material: crewCollarMaterial))
        place(crewRing, in: crewCollarNode, at: (0, 0.80, 0))
        upperBody.addChildNode(crewCollarNode)

        // Head pivot at the neck top.
        place(headPivot, in: upperBody, at: (0, 0.98, 0))
        place(headNode, in: headPivot, at: (0, 0.51, 0))
    }

    private func buildArms() {
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let shoulder = side < 0 ? leftShoulder : rightShoulder
            let elbow = side < 0 ? leftElbow : rightElbow

            place(shoulder, in: upperBody, at: (sideValue * 0.48, 0.68, 0))

            let shoulderBall = SCNNode(geometry: sphereGeometry(radius: 0.165, material: sweaterMaterial))
            place(shoulderBall, in: shoulder)

            let upperArm = SCNNode(geometry: capsuleGeometry(radius: 0.135, height: 0.50, material: sweaterMaterial))
            place(upperArm, in: shoulder, at: (0, -0.25, 0))

            place(elbow, in: shoulder, at: (0, -0.46, 0))

            let elbowBall = SCNNode(geometry: sphereGeometry(radius: 0.12, material: sweaterMaterial))
            place(elbowBall, in: elbow)

            let forearm = SCNNode(geometry: capsuleGeometry(radius: 0.115, height: 0.46, material: sweaterMaterial))
            place(forearm, in: elbow, at: (0, -0.22, 0))

            let wristCuff = SCNNode(geometry: cylinderGeometry(radius: 0.12, height: 0.08, material: sweaterMaterial))
            place(wristCuff, in: elbow, at: (0, -0.43, 0))

            // Hand with palm, four fingers, and a thumb.
            let hand = SCNNode()
            place(hand, in: elbow, at: (0, -0.44, 0))

            let palm = SCNNode(geometry: sphereGeometry(radius: 0.115, material: skinMaterial))
            place(palm, in: hand, at: (0, -0.09, 0), scale: (0.88, 1.05, 0.64))

            let fingerOffsets: [CGFloat] = [-0.072, -0.024, 0.024, 0.072]
            for (index, offset) in fingerOffsets.enumerated() {
                let length: CGFloat = index == 1 || index == 2 ? 0.16 : 0.14
                let finger = SCNNode(geometry: capsuleGeometry(radius: 0.031, height: length, material: skinMaterial))
                place(finger, in: hand, at: (offset, -0.205, 0.0), euler: (0, 0, offset * 1.1))
            }

            let thumb = SCNNode(geometry: capsuleGeometry(radius: 0.036, height: 0.14, material: skinMaterial))
            place(thumb, in: hand, at: (-sideValue * 0.098, -0.075, 0.02), euler: (0, 0, -sideValue * 0.7))
        }
    }

    private func buildHead() {
        // Skull: slightly taller than wide, soft Pixar proportion.
        let skull = SCNNode(geometry: sphereGeometry(radius: 0.56, material: skinMaterial))
        place(skull, in: headNode, scale: (1.0, 1.06, 0.97))

        // Ears.
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let ear = SCNNode(geometry: sphereGeometry(radius: 0.14, material: skinMaterial))
            place(ear, in: headNode, at: (sideValue * 0.555, 0.02, -0.01), scale: (0.50, 1.02, 0.76))
            let innerEar = SCNNode(geometry: sphereGeometry(radius: 0.08, material: innerEarMaterial))
            place(innerEar, in: headNode, at: (sideValue * 0.595, 0.02, 0.015), scale: (0.28, 0.86, 0.58))
        }

        // Rosy cheeks.
        for side in [-1.0, 1.0] {
            let cheek = SCNNode(geometry: sphereGeometry(radius: 0.10, material: blushMaterial))
            place(cheek, in: headNode, at: (CGFloat(side) * 0.30, -0.095, 0.46), scale: (1.0, 0.55, 0.22))
        }

        // Big eyes: white, blue iris, pupil, and a bright highlight.
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let eye = side < 0 ? leftEye : rightEye
            place(eye, in: headNode, at: (sideValue * 0.215, 0.075, 0.455))

            let white = SCNNode(geometry: sphereGeometry(radius: 0.16, material: eyeWhiteMaterial))
            place(white, in: eye, scale: (0.95, 1.12, 0.45))

            let iris = SCNNode(geometry: sphereGeometry(radius: 0.08, material: irisMaterial))
            place(iris, in: eye, at: (0, 0, 0.052), scale: (1, 1, 0.30))

            let pupil = SCNNode(geometry: sphereGeometry(radius: 0.048, material: pupilMaterial))
            place(pupil, in: eye, at: (0, 0, 0.066), scale: (1, 1, 0.28))

            let glint = SCNNode(geometry: sphereGeometry(radius: 0.022, material: glintMaterial))
            place(glint, in: eye, at: (-0.028, 0.04, 0.082))
        }

        // Eyebrows sit above the glasses.
        leftBrow.geometry = capsuleGeometry(radius: 0.034, height: 0.25, material: hairMaterial)
        place(leftBrow, in: headNode, at: (-0.215, 0.305, 0.49), euler: (0, 0, .pi / 2 - 0.10))
        rightBrow.geometry = capsuleGeometry(radius: 0.034, height: 0.25, material: hairMaterial)
        place(rightBrow, in: headNode, at: (0.215, 0.305, 0.49), euler: (0, 0, .pi / 2 + 0.10))

        // Rounded nose.
        let nose = SCNNode(geometry: sphereGeometry(radius: 0.115, material: noseMaterial))
        place(nose, in: headNode, at: (0, -0.055, 0.535), scale: (0.95, 0.92, 1.05))

        // Closed smile: overlapping rounded dots form one smooth curve.
        let smileCount = 9
        for index in 0..<smileCount {
            let u = CGFloat(index) / CGFloat(smileCount - 1) * 2 - 1
            let x = u * 0.125
            let y = -0.222 - 0.042 * (1 - u * u)
            let radius: CGFloat = 0.024 + 0.008 * (1 - u * u)
            let dot = SCNNode(geometry: sphereGeometry(radius: radius, material: mouthMaterial))
            place(dot, in: smileNode, at: (x, y, 0.497))
        }
        headNode.addChildNode(smileNode)

        // Open mouth for speaking: dark cavity with a small tongue.
        place(openMouthNode, in: headNode, at: (0, -0.255, 0.47))
        let cavity = SCNNode(geometry: sphereGeometry(radius: 0.105, material: mouthMaterial))
        place(cavity, in: openMouthNode, scale: (1.15, 1.0, 0.36))
        let tongue = SCNNode(geometry: sphereGeometry(radius: 0.06, material: tongueMaterial))
        place(tongue, in: openMouthNode, at: (0, -0.045, 0.02), scale: (1.0, 0.55, 0.35))
        openMouthNode.isHidden = true

        // Swept-back hair: dark cap with a side-swept forelock and gray temples.
        let hairTop = SCNNode(geometry: sphereGeometry(radius: 0.54, material: hairMaterial))
        place(hairTop, in: headNode, at: (0, 0.37, -0.16), scale: (1.02, 0.70, 0.95))

        let forelock = SCNNode(geometry: sphereGeometry(radius: 0.22, material: hairMaterial))
        place(
            forelock,
            in: headNode,
            at: (0.10, 0.50, 0.24),
            scale: (1.15, 0.36, 0.72),
            euler: (0, 0, -0.30)
        )

        let forelockStreak = SCNNode(geometry: sphereGeometry(radius: 0.17, material: hairGrayMaterial))
        place(
            forelockStreak,
            in: headNode,
            at: (0.03, 0.525, 0.265),
            scale: (1.05, 0.26, 0.60),
            euler: (0, 0, -0.30)
        )

        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let sideHair = SCNNode(geometry: sphereGeometry(radius: 0.16, material: hairGrayMaterial))
            place(sideHair, in: headNode, at: (sideValue * 0.50, 0.17, -0.02), scale: (0.48, 0.85, 0.85))
            let sideburn = SCNNode(geometry: sphereGeometry(radius: 0.085, material: beardMaterial))
            place(sideburn, in: headNode, at: (sideValue * 0.52, -0.02, 0.11), scale: (0.45, 1.05, 0.65))
        }

        // Short trimmed beard that wraps smoothly around the chin and jaw.
        let chinBeard = SCNNode(geometry: sphereGeometry(radius: 0.22, material: beardMaterial))
        place(chinBeard, in: headNode, at: (0, -0.46, 0.29), scale: (1.12, 0.44, 0.70))
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let connector = SCNNode(geometry: sphereGeometry(radius: 0.16, material: beardMaterial))
            place(connector, in: headNode, at: (sideValue * 0.15, -0.435, 0.32), scale: (0.90, 0.48, 0.62))
            let jawBeard = SCNNode(geometry: sphereGeometry(radius: 0.16, material: beardMaterial))
            place(jawBeard, in: headNode, at: (sideValue * 0.27, -0.385, 0.29), scale: (0.70, 0.55, 0.62))
            let mustache = SCNNode(geometry: sphereGeometry(radius: 0.065, material: beardMaterial))
            place(mustache, in: headNode, at: (sideValue * 0.08, -0.165, 0.50), scale: (1.20, 0.38, 0.42))
        }

        // Round glasses: open frames, bridge, temples, and a small lens glint.
        for side in [-1.0, 1.0] {
            let sideValue = CGFloat(side)
            let frame = SCNNode(geometry: torusGeometry(ringRadius: 0.19, pipeRadius: 0.021, material: frameMaterial))
            place(frame, in: glassesNode, at: (sideValue * 0.215, 0.075, 0.60), euler: (.pi / 2, 0, 0))

            let glint = SCNNode(geometry: sphereGeometry(radius: 0.05, material: lensGlintMaterial))
            place(
                glint,
                in: glassesNode,
                at: (sideValue * 0.215 - 0.055, 0.145, 0.605),
                scale: (1.15, 0.28, 0.14),
                euler: (0, 0, -0.65)
            )

            let temple = SCNNode(geometry: cylinderGeometry(radius: 0.016, height: 0.56, material: frameMaterial))
            place(temple, in: glassesNode, at: (sideValue * 0.44, 0.075, 0.33), euler: (.pi / 2, 0, 0))
        }
        let bridge = SCNNode(geometry: cylinderGeometry(radius: 0.018, height: 0.10, material: frameMaterial))
        place(bridge, in: glassesNode, at: (0, 0.085, 0.60), euler: (0, 0, .pi / 2))
        headNode.addChildNode(glassesNode)
    }

    // MARK: Configuration

    private func applyConfig(_ config: AvatarConfig) {
        glassesNode.isHidden = !SteveCharacterLook.usesGlasses(config)
        let turtleneck = SteveCharacterLook.usesTurtleneck(config)
        collarNode.isHidden = !turtleneck
        crewCollarNode.isHidden = turtleneck

        let sweater = SteveCharacterLook.sweaterColor(turtleneck: turtleneck)
        sweaterMaterial.diffuse.contents = platformColor(sweater.red, sweater.green, sweater.blue)

        let roughness = SteveCharacterLook.surfaceRoughness(for: config)
        sweaterMaterial.roughness.contents = NSNumber(value: min(1.0, roughness + 0.18))
        crewCollarMaterial.roughness.contents = NSNumber(value: min(1.0, roughness + 0.18))
        denimMaterial.roughness.contents = NSNumber(value: roughness)
        denimCuffMaterial.roughness.contents = NSNumber(value: roughness)
        skinMaterial.roughness.contents = NSNumber(value: max(0.25, roughness * 0.8))
        hairMaterial.roughness.contents = NSNumber(value: roughness)
        hairGrayMaterial.roughness.contents = NSNumber(value: roughness)
        beardMaterial.roughness.contents = NSNumber(value: roughness)
        sneakerMaterial.roughness.contents = NSNumber(value: roughness)

        let glow = min(max(config.glowIntensity, 0), 1)
        let halo = config.hasAccessory(.halo)
        let primary = config.primaryColor
        let keyColor = RGBAColor(
            red: 0.74 + primary.red * 0.26,
            green: 0.74 + primary.green * 0.26,
            blue: 0.74 + primary.blue * 0.26
        )
        keyNode.light?.color = platformColor(keyColor.red, keyColor.green, keyColor.blue)
        keyNode.light?.intensity = 780
        rimNode.light?.color = platformColor(
            config.accentColor.red,
            config.accentColor.green,
            config.accentColor.blue
        )
        rimNode.light?.intensity = CGFloat(300 + glow * 320 + (halo ? 60 : 0))
        fillNode.light?.intensity = 320
        ambientNode.light?.intensity = 280
    }

    // MARK: Animation

    private func resetPose() {
        characterRoot.position = v3(0, 0, 0)
        characterRoot.eulerAngles = v3(0, 0, 0)
        characterRoot.scale = v3(1, 1, 1)
        upperBody.position = v3(0, 0, 0)
        upperBody.eulerAngles = v3(0, 0, 0)
        headPivot.position = v3(0, 0.98, 0)
        headPivot.eulerAngles = v3(0, 0, 0)
        headNode.eulerAngles = v3(0, 0, 0)

        leftEye.scale = v3(1, 1, 1)
        rightEye.scale = v3(1, 1, 1)
        leftBrow.position = v3(-0.215, 0.305, 0.49)
        rightBrow.position = v3(0.215, 0.305, 0.49)

        smileNode.isHidden = false
        openMouthNode.isHidden = true
        openMouthNode.scale = v3(1, 1, 1)

        leftHip.eulerAngles = v3(0, 0, 0)
        rightHip.eulerAngles = v3(0, 0, 0)
        leftKnee.eulerAngles = v3(0, 0, 0)
        rightKnee.eulerAngles = v3(0, 0, 0)

        // Relaxed arms with a small outward angle and a soft elbow bend.
        leftShoulder.eulerAngles = v3(0.04, 0, -0.20)
        rightShoulder.eulerAngles = v3(0.04, 0, 0.20)
        leftElbow.eulerAngles = v3(-0.24, 0, 0.10)
        rightElbow.eulerAngles = v3(-0.24, 0, -0.10)
    }

    func update(
        pose: PixelStevePose,
        state: AvatarState,
        config: AvatarConfig,
        time: TimeInterval,
        facingLeft: Bool,
        isWalking: Bool,
        command: AvatarCommandPose? = nil,
        mood: Mood = .neutral,
        highContrast: Bool = false
    ) {
        guard isLoaded else { return }
        if appliedConfig != config {
            applyConfig(config)
            appliedConfig = config
        }
        resetPose()

        let energy = min(max(config.animationEnergy, 0), 1)
        let speed = 0.72 + energy * 0.5
        let t = time

        // Shared idle layer: breathing, a small head drift, and blinking.
        let breath = CGFloat(sin(t * 1.65 * speed))
        let idleScale = CGFloat(0.45 + energy * 0.55)

        var headPitch = CGFloat(sin(t * 0.42 * speed)) * 1.5 * idleScale
        var headYaw = CGFloat(sin(t * 0.50 * speed + 0.4)) * 2.6 * idleScale
        var headRoll = CGFloat(sin(t * 0.35 * speed + 0.8)) * 1.1 * idleScale
        var lean: CGFloat = 0
        var jump: CGFloat = 0
        var rootYaw: CGFloat = 0
        var rootRoll: CGFloat = 0
        var bob = breath * 0.012
        var hipLX: CGFloat = 0
        var hipRX: CGFloat = 0
        var kneeLX: CGFloat = 0
        var kneeRX: CGFloat = 0
        var armL = (shoulderX: CGFloat(0.04), shoulderZ: CGFloat(-0.20), elbowX: CGFloat(-0.24), elbowZ: CGFloat(0.10))
        var armR = (shoulderX: CGFloat(0.04), shoulderZ: CGFloat(0.20), elbowX: CGFloat(-0.24), elbowZ: CGFloat(-0.10))
        var browLift: CGFloat = 0
        var eyeSquint: CGFloat = 1.0

        // Short hop when called again or tapped.
        if pose.bobOffset < 0 {
            jump += CGFloat(-pose.bobOffset) * 0.14
        }

        // Blink every few seconds.
        let blinkCycle = t.truncatingRemainder(dividingBy: 3.6)
        var blink: CGFloat = 0
        if blinkCycle >= 0 && blinkCycle < 0.15 {
            blink = CGFloat(sin(blinkCycle / 0.15 * .pi))
        }

        switch state {
        case .dormant:
            break

        case .idle:
            if isWalking {
                let pace = 6.0 + energy * 3.0
                let step = t * pace
                let swing = CGFloat(sin(step))
                hipLX = swing * 0.52
                hipRX = -swing * 0.52
                kneeLX = max(0, -swing) * 0.65
                kneeRX = max(0, swing) * 0.65
                armL.shoulderX = -swing * 0.42
                armR.shoulderX = swing * 0.42
                headYaw += facingLeft ? -8 : 8
                rootYaw = facingLeft ? -0.22 : 0.22
                jump += abs(CGFloat(sin(step))) * 0.035
            }

        case .emerging:
            headYaw += CGFloat(sin(t * 3.0)) * 2.0

        case .listening:
            headRoll += 8.0
            headYaw += CGFloat(sin(t * 1.1)) * 3.5
            headPitch += 2.0
            lean = 0.035
            browLift = 0.035
            eyeSquint = 1.04
            // Right hand cupped near the ear.
            armR.shoulderX = -0.22
            armR.shoulderZ = 0.34
            armR.elbowX = -1.35
            armR.elbowZ = 0.10

        case .thinking:
            headRoll -= 7.0
            headPitch += 6.0
            headYaw -= 4.0
            browLift = 0.05
            armR.shoulderX = -0.85
            armR.shoulderZ = -0.30
            armR.elbowX = -1.95
            armR.elbowZ = 0.06

        case .speaking(let amplitude):
            let level = min(max(amplitude, 0), 1)
            let talk = max(level, 0.25)
            let flutter = abs(sin(t * 11.0))
            smileNode.isHidden = true
            openMouthNode.isHidden = false
            let mouthTalk = CGFloat(talk)
            let mouthFlutter = CGFloat(0.50 + 0.50 * flutter)
            let mouthScaleY: CGFloat = 0.26 + 0.80 * mouthTalk * mouthFlutter
            openMouthNode.scale = v3(1.0, mouthScaleY, 1.0)
            headPitch += CGFloat(sin(t * 4.6)) * CGFloat(1.2 + level * 2.8)
            headYaw += CGFloat(sin(t * 2.2)) * CGFloat(2.5 + level * 2.0)
            headRoll += CGFloat(sin(t * 1.4)) * 1.4
            browLift = CGFloat(0.02 + level * 0.045)
            eyeSquint = 0.94
            bob += CGFloat(sin(t * 4.6)) * CGFloat(0.008 * level)

            // Friendly talking gestures with both hands.
            let leftWave = CGFloat(0.5 + 0.5 * sin(t * 3.1 * speed))
            let rightWave = CGFloat(0.5 + 0.5 * sin(t * 3.1 * speed + 1.5))
            let lift = CGFloat(0.35 + 0.55 * level)
            armL.shoulderX = -0.10 - lift * leftWave * 0.55
            armL.shoulderZ = -0.20 - 0.10 - lift * leftWave * 0.20
            armL.elbowX = -0.42 - lift * leftWave * 0.95
            armR.shoulderX = -0.10 - lift * rightWave * 0.55
            armR.shoulderZ = 0.20 + 0.10 + lift * rightWave * 0.20
            armR.elbowX = -0.42 - lift * rightWave * 0.95

        case .dismissing:
            break
        }

        // Command animation layer: jump, spin, dance, or a held sit pose.
        if let command {
            let p = CGFloat(min(max(command.progress, 0), 1))
            switch command.action {
            case .jump:
                let arc = sin(p * .pi)
                jump += arc * 0.34
                hipLX -= arc * 0.38
                hipRX -= arc * 0.38
                kneeLX += arc * 0.55
                kneeRX += arc * 0.55
                armL.shoulderX -= arc * 0.35
                armR.shoulderX -= arc * 0.35
                armL.shoulderZ -= arc * 0.85
                armR.shoulderZ += arc * 0.85
                browLift += arc * 0.03
            case .spin:
                let eased = p * p * (3 - 2 * p)
                rootYaw += eased * 2 * .pi
                jump += sin(p * .pi) * 0.08
                armL.shoulderZ -= 0.35
                armR.shoulderZ += 0.35
            case .dance:
                let phase = Double(command.progress) * 2 * Double.pi * 3
                let wave = CGFloat(sin(phase))
                let bounce = abs(CGFloat(sin(phase)))
                rootRoll = wave * 0.16
                rootYaw = wave * 0.35
                jump += bounce * 0.09
                hipLX = -wave * 0.45
                hipRX = wave * 0.45
                kneeLX = max(0, wave) * 0.55
                kneeRX = max(0, -wave) * 0.55
                armL.shoulderX = -0.25
                armR.shoulderX = -0.25
                armL.shoulderZ = -1.65 + wave * 0.55
                armR.shoulderZ = 1.65 + wave * 0.55
                armL.elbowX = -0.6
                armR.elbowX = -0.6
                headRoll += wave * 9
                browLift += 0.03
                eyeSquint = 0.92
            case .sit:
                jump -= 0.34
                hipLX = -1.35
                hipRX = -1.35
                kneeLX = 1.30
                kneeRX = 1.30
                armL.shoulderX = 0.28
                armR.shoulderX = 0.28
                armL.shoulderZ = -0.12
                armR.shoulderZ = 0.12
                armL.elbowX = -0.55
                armR.elbowX = -0.55
                headPitch -= 1.5
            default:
                break
            }
        }

        // Mood layer: adjust expression based on current mood.
        browLift += mood.browLift
        eyeSquint *= mood.eyeSquint
        headRoll += mood.headRoll * degree

        // Apply the pose.
        characterRoot.position = v3(0, jump + bob, 0)
        let stretch: CGFloat = jump > 0.01 ? 1.025 : 1.0
        characterRoot.scale = v3(1.0 / stretch, stretch, 1.0 / stretch)
        characterRoot.eulerAngles = v3(0, rootYaw, rootRoll)

        upperBody.position = v3(0, breath * 0.010, 0)
        upperBody.eulerAngles = v3(lean, 0, 0)

        let degree = CGFloat.pi / 180
        headPivot.eulerAngles = v3(-headPitch * degree, headYaw * degree, headRoll * degree)

        let eyeScaleY = max(0.08, (1.0 - blink * 0.92) * eyeSquint)
        leftEye.scale = v3(1, eyeScaleY, 1)
        rightEye.scale = v3(1, eyeScaleY, 1)
        leftBrow.position = v3(-0.215, 0.305 + browLift, 0.49)
        rightBrow.position = v3(0.215, 0.305 + browLift + (state == .thinking ? 0.015 : 0), 0.49)

        leftHip.eulerAngles = v3(hipLX, 0, 0)
        rightHip.eulerAngles = v3(hipRX, 0, 0)
        leftKnee.eulerAngles = v3(kneeLX, 0, 0)
        rightKnee.eulerAngles = v3(kneeRX, 0, 0)

        let sway = breath * 0.015
        leftShoulder.eulerAngles = v3(armL.shoulderX, 0, armL.shoulderZ + sway)
        rightShoulder.eulerAngles = v3(armR.shoulderX, 0, armR.shoulderZ - sway)
        leftElbow.eulerAngles = v3(armL.elbowX, 0, armL.elbowZ)
        rightElbow.eulerAngles = v3(armR.elbowX, 0, armR.elbowZ)
    }
}

// MARK: - SwiftUI wrapper

/// Renders the full-body Pixar-style 3D Steve character with a soft contact
/// shadow. The view is driven by `AvatarRigController` state and timeline time.
public struct SteveCharacterSceneView: View {
    private let pose: PixelStevePose
    private let state: AvatarState
    private let config: AvatarConfig
    private let time: TimeInterval
    private let isAnimated: Bool
    private let facingLeft: Bool
    private let isWalking: Bool
    private let command: AvatarCommandPose?
    /// Steve's current mood, shaping avatar expressions.
    private let mood: Mood
    /// When true, draws a bold white outline around the character for visibility.
    private let highContrast: Bool

    public init(
        pose: PixelStevePose,
        state: AvatarState,
        config: AvatarConfig,
        time: TimeInterval,
        isAnimated: Bool,
        facingLeft: Bool = false,
        isWalking: Bool = false,
        command: AvatarCommandPose? = nil,
        mood: Mood = .neutral,
        highContrast: Bool = false
    ) {
        self.pose = pose
        self.state = state
        self.config = config
        self.time = time
        self.isAnimated = isAnimated
        self.facingLeft = facingLeft
        self.isWalking = isWalking
        self.command = command
        self.mood = mood
        self.highContrast = highContrast
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [Color.black.opacity(0.34), Color.black.opacity(0.0)],
                            center: .center,
                            startRadius: 1,
                            endRadius: side * 0.24
                        )
                    )
                    .frame(width: side * 0.52, height: side * 0.085)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * 0.94)
                SteveCharacterSceneRepresentable(
                    pose: pose,
                    state: state,
                    config: config,
                    time: isAnimated ? time : 0,
                    isAnimated: isAnimated,
                    facingLeft: facingLeft,
                    isWalking: isWalking,
                    command: command,
                    mood: mood
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(
            Group {
                if highContrast {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.white, lineWidth: 4)
                        .padding(4)
                }
            }
        )
    }
}
}

#if os(iOS)
@MainActor
private struct SteveCharacterSceneRepresentable: UIViewRepresentable {
    let pose: PixelStevePose
    let state: AvatarState
    let config: AvatarConfig
    let time: TimeInterval
    let isAnimated: Bool
    let facingLeft: Bool
    let isWalking: Bool
    let command: AvatarCommandPose?
    let mood: Mood
    let highContrast: Bool

    @MainActor
    final class Coordinator {
        let controller = SteveCharacterSceneController()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        configure(view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        apply(to: view, controller: context.coordinator.controller)
        view.setNeedsDisplay()
    }

    private func configure(_ view: SCNView, coordinator: Coordinator) {
        view.scene = coordinator.controller.scene
        view.pointOfView = coordinator.controller.cameraNode
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isPlaying = isAnimated
        view.rendersContinuously = isAnimated
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        apply(to: view, controller: coordinator.controller)
    }

    private func apply(to view: SCNView, controller: SteveCharacterSceneController) {
        controller.update(
            pose: pose,
            state: state,
            config: config,
            time: time,
            facingLeft: facingLeft,
            isWalking: isWalking,
            command: command,
            command: command,
            mood: mood,
            highContrast: highContrast
        )
        view.rendersContinuously = isAnimated
    }
}
#elseif os(macOS)
@MainActor
private struct SteveCharacterSceneRepresentable: NSViewRepresentable {
    let pose: PixelStevePose
    let state: AvatarState
    let config: AvatarConfig
    let time: TimeInterval
    let isAnimated: Bool
    let facingLeft: Bool
    let isWalking: Bool
    let command: AvatarCommandPose?
    let mood: Mood
    let highContrast: Bool

    @MainActor
    final class Coordinator {
        let controller = SteveCharacterSceneController()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        configure(view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        apply(to: context.coordinator.controller)
        view.rendersContinuously = isAnimated
        view.needsDisplay = true
    }

    private func configure(_ view: SCNView, coordinator: Coordinator) {
        view.scene = coordinator.controller.scene
        view.pointOfView = coordinator.controller.cameraNode
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.isPlaying = isAnimated
        view.rendersContinuously = isAnimated
        view.preferredFramesPerSecond = 30
        apply(to: coordinator.controller)
    }

    private func apply(to controller: SteveCharacterSceneController) {
        controller.update(
            pose: pose,
            state: state,
            config: config,
            time: time,
            facingLeft: facingLeft,
            isWalking: isWalking,
            command: command,
            mood: mood,
            highContrast: highContrast
        )
    }
}
#endif
