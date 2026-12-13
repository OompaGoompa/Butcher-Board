import SceneKit
import UIKit
import CoreImage

/// Loads the tileable textures bundled in Resources/Textures.
enum TextureLibrary {
    private static var cache: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let c = cache[name] { return c }
        guard let path = Bundle.main.path(forResource: name, ofType: "jpg"),
              let img = UIImage(contentsOfFile: path) else { return nil }
        cache[name] = img
        return img
    }

    /// A texture recoloured for an animal built on another one (pale veal, dark bison). `key` is "meat",
    /// "white" (white poultry meat) or "fat"; with no tint for the animal the texture comes back as it is.
    static func tinted(_ name: String, _ animalId: String, key: String) -> UIImage? {
        guard let img = image(name) else { return nil }
        guard let t = Species.tint(animalId, key) ?? (key == "white" ? Species.tint(animalId, "meat") : nil),
              t.count >= 6 else { return img }
        let ck = "\(name)|\(animalId)|\(key)"
        if let c = cache[ck] { return c }
        guard let cg = img.cgImage, let f = CIFilter(name: "CIColorMatrix") else { return img }
        let ci = CIImage(cgImage: cg)
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(CIVector(x: CGFloat(t[0]), y: 0, z: 0, w: 0), forKey: "inputRVector")
        f.setValue(CIVector(x: 0, y: CGFloat(t[1]), z: 0, w: 0), forKey: "inputGVector")
        f.setValue(CIVector(x: 0, y: 0, z: CGFloat(t[2]), w: 0), forKey: "inputBVector")
        f.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        f.setValue(CIVector(x: CGFloat(t[3]), y: CGFloat(t[4]), z: CGFloat(t[5]), w: 0), forKey: "inputBiasVector")
        // work on the stored values, as the tints were chosen on the image files themselves
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        guard let out = f.outputImage?.cropped(to: ci.extent),
              let cgo = ctx.createCGImage(out, from: ci.extent) else { return img }
        let r = UIImage(cgImage: cgo)
        cache[ck] = r
        return r
    }

    private static func meatKey(_ level: String?) -> String { level == "white" ? "white" : "meat" }

    static func species(_ animalId: String) -> String {
        let k = Species.kind(animalId)
        return k == "deer" ? "venison" : k
    }

    /// Meat texture for a species and grade ("hi", "med", "lean", "belly", "white", "dark").
    static func meat(_ animalId: String, _ level: String?) -> UIImage? {
        let sp = species(animalId)
        if level == "belly", let b = image("pork_belly") { return b }
        let order: [String]
        switch level ?? "med" {
        case "hi": order = ["hi", "med", "lean", "dark", "white"]
        case "lean": order = ["lean", "med", "dark", "white"]
        case "white": order = ["white", "dark"]
        case "dark": order = ["dark", "white"]
        default: order = ["med", "lean", "dark", "white"]
        }
        for o in order where image("\(sp)_meat_\(o)") != nil {
            return tinted("\(sp)_meat_\(o)", animalId, key: meatKey(o == "white" ? "white" : level))
        }
        return nil
    }

    /// Steak-scale cut face (fine bundles and marbling) for close-ups.
    static func closeup(_ animalId: String, _ level: String?) -> UIImage? {
        let lv = level ?? "med"
        let name: String
        switch Species.kind(animalId) {
        case "beef": name = "cu_beef_" + (["hi", "med", "lean"].contains(lv) ? lv : "med")
        case "pork": name = (lv == "lean" || lv == "white") ? "cu_pork_lean" : "cu_pork_med"
        case "lamb": name = (lv == "lean") ? "cu_lamb_lean" : "cu_lamb_med"
        case "deer": name = "cu_venison_lean"
        case "chicken": name = lv == "white" ? "cu_chicken_white" : "cu_chicken_dark"
        default: name = ""
        }
        return tinted(name, animalId, key: meatKey(lv)) ?? meat(animalId, level)
    }

    /// What the outside of a dressed carcass looks like.
    static func carcassOuter(_ animalId: String) -> UIImage? {
        let name: String
        switch Species.kind(animalId) {
        case "pork": name = "pork_rind"
        case "chicken": name = "chicken_skin"
        case "deer": name = "silverskin"
        case "lamb": name = "fat_white"
        default: name = "fat_beef"
        }
        return tinted(name, animalId, key: "fat")
    }

    static func fat(_ animalId: String) -> UIImage? {
        switch Species.kind(animalId) {
        case "chicken": return tinted("chicken_skin", animalId, key: "fat")
        case "beef": return tinted("fat_beef", animalId, key: "fat")
        default: return tinted("fat_white", animalId, key: "fat")
        }
    }

    /// Lean meat under thin fat on the outside of a carcass's legs.
    static func carcassLean(_ animalId: String) -> UIImage? {
        image("carcass_lean_\(animalId)") ?? tinted("carcass_lean_\(Species.kind(animalId))", animalId, key: "meat")
    }

    static func hide(_ animalId: String) -> UIImage? { image("hide_\(animalId)") ?? image("hide_\(Species.kind(animalId))") }
    /// The coat for one part of a live animal: a lamb's face and legs have short hair, not wool.
    static func coatName(_ animalId: String, slot: String?) -> String {
        if let c = Species.coat(animalId, slot: slot) { return c }
        if animalId == "lamb", let s = slot, ["head", "nose", "foreleg_lower", "hindleg_lower"].contains(s) {
            return "hide_lamb_face"
        }
        return image("hide_\(animalId)") != nil ? "hide_\(animalId)" : "hide_\(Species.kind(animalId))"
    }
    /// How many times the coat repeats per metre on generated meshes.
    static func coatScale(_ name: String) -> Float {
        switch name {
        case "hide_lamb": return 1.3
        case "hide_chicken": return 1.8
        case "hide_lamb_face": return 4
        default: return 3
        }
    }
    static var bone: UIImage? { image("bone") }

    /// Sawn bone face: spongy bone with red marrow.
    static func boneCut(_ animalId: String) -> UIImage? {
        (Species.kind(animalId) == "chicken" ? image("bone_cut_chicken") : nil) ?? image("bone_cut") ?? bone
    }

    /// Outside of a bone: ivory with periosteum and scraps of meat.
    static var boneOuter: UIImage? { image("bone_outer") ?? bone }

    /// Outside of a muscle that was separated along its seams (membrane, grain, seam fat).
    static func muscleOuter(_ animalId: String, _ level: String?) -> UIImage? {
        let name: String
        switch Species.kind(animalId) {
        case "chicken": name = level == "white" ? "out_chicken_white" : "out_chicken_dark"
        default: name = "out_" + species(animalId)
        }
        return tinted(name, animalId, key: meatKey(level)) ?? meat(animalId, level)
    }

    /// The cut face of a piece of meat, at the same scale as the close-ups (belly keeps its layers).
    static func cutFace(_ animalId: String, _ level: String?) -> UIImage? {
        if level == "belly", let b = image("pork_belly") { return b }
        return closeup(animalId, level)
    }

    /// Normal map that goes with a texture, if there is one ("<name>_n").
    static func normal(_ name: String) -> UIImage? { image(name + "_n") }

    static func fatName(_ animalId: String) -> String {
        Species.kind(animalId) == "beef" ? "fat_beef" : "fat_white"
    }
}

/// How a node should be drawn this frame.
struct PaintStyle {
    var highlight = false
    var dim = false
    var flash: UIColor? = nil
    var transparency: CGFloat = 1
}

enum NodeRole {
    case region, shape, piece
}

enum Painter {
    static let accentGlow = UIColor(red: 0.26, green: 0.13, blue: 0.02, alpha: 1)

    /// Whether a shape is drawn at all in the realistic carcass look (heads, hooves etc. are removed at slaughter).
    static func visibleInCarcass(_ node: PartNode, animalId: String) -> Bool {
        switch node.slot {
        case "eye", "horn", "antler", "comb", "hoof", "beak": return false
        case "nose": return Species.kind(animalId) == "pork"
        case "head": return Species.kind(animalId) == "pork" && node.partId != nil
        default: return node.partId != nil
        }
    }

    static func decorColor(_ slot: String, animalId: String) -> UIColor? {
        if let hex = Species.color(animalId, slot) { return UIColor(hex: hex) }
        switch slot {
        case "eye": return UIColor(hex: "#16110E")
        case "nose": return Species.kind(animalId) == "pork" ? UIColor(hex: "#D9928A") : UIColor(hex: "#3A2A28")
        case "beak", "foot": return UIColor(hex: "#E2B34A")
        case "comb": return UIColor(hex: "#CF2F2A")
        case "hoof": return UIColor(hex: "#2F2620")
        case "horn", "antler": return UIColor(hex: "#E2D3B0")
        default: return nil
        }
    }

    static func paint(_ node: PartNode, look: ModelLook, animalId: String, style: PaintStyle) {
        for g in node.geometryNodes {
            guard let mats = g.geometry?.materials else { continue }
            let primitive = g.geometry.map { type(of: $0) != SCNGeometry.self } ?? false
            for (i, m) in mats.enumerated() {
                if let name = m.name, name.hasPrefix(RealCutBuilder.materialPrefix) {
                    // real-cut materials are set up when built; only emphasis changes
                    let base = RealCutBuilder.baseMultiply(name)
                    m.multiply.contents = style.dim ? base.scaled(0.7) : base
                    if let f = style.flash {
                        m.emission.contents = f.scaled(0.55)
                    } else if style.highlight {
                        m.emission.contents = accentGlow
                    } else {
                        m.emission.contents = UIColor.black
                    }
                    m.transparency = style.transparency
                    m.writesToDepthBuffer = style.transparency >= 1
                    continue
                }
                configure(m, element: i, node: node, look: look, animalId: animalId, primitive: primitive)
                // emphasis
                m.multiply.contents = style.dim ? UIColor(white: look == .chart ? 1 : 0.7, alpha: 1) : UIColor.white
                if let f = style.flash {
                    m.emission.contents = f.scaled(0.55)
                } else if style.highlight {
                    m.emission.contents = look == .chart ? node.baseColor.scaled(0.35) : accentGlow
                } else {
                    m.emission.contents = UIColor.black
                }
                m.transparency = style.transparency < 1 ? (i == 0 ? style.transparency : style.transparency * 0.4) : 1
                m.writesToDepthBuffer = style.transparency >= 1
            }
            // dimming for chart look is done by colour mixing
            let isReal = mats.first?.name?.hasPrefix(RealCutBuilder.materialPrefix) ?? false
            if isReal { continue }
            if look == .chart && style.dim && style.flash == nil {
                for (i, m) in mats.enumerated() {
                    let c = node.baseColor.mixed(with: UIColor(white: 0.68, alpha: 1), amount: 0.8)
                    m.diffuse.contents = i == 0 ? c : i == 2 ? c.mixed(with: .white, amount: 0.5) : SceneBuilder.cutFaceColor(c)
                }
            }
            if let f = style.flash, look == .chart {
                for m in mats { m.diffuse.contents = f }
            }
        }
    }

    /// Soft, velvety edge light for hair, wool and feathers: a coat catches the light at grazing angles.
    static let coatShader = """
    #pragma body
    float bbRim = 1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    _surface.diffuse.rgb *= (0.88 + 0.55 * bbRim * bbRim);
    """

    static func setShader(_ m: SCNMaterial, _ src: String?) {
        let cur = m.shaderModifiers?[.surface]
        if cur == src { return }
        m.shaderModifiers = src.map { [.surface: $0] }
    }

    /// The live animal's coat (hair, wool, skin or feathers) with its bump map.
    static func applyCoat(_ m: SCNMaterial, animalId: String, slot: String?, primitive: Bool) {
        let name = TextureLibrary.coatName(animalId, slot: slot)
        let own = name == "hide_\(animalId)" ? Species.coatScale(animalId).map { Float($0) } : nil
        let scale = (own ?? TextureLibrary.coatScale(name)) * (primitive ? 0.5 : 1)
        let bump: CGFloat = Species.kind(animalId) == "pork" ? 0.5 : Species.kind(animalId) == "lamb" && name == "hide_lamb" ? 1.0 : 0.8
        setTexture(m, TextureLibrary.image(name), scale: scale, fallback: Palette.unmapped,
                   normal: TextureLibrary.normal(name), bump: bump)
        m.specular.contents = UIColor(white: Species.kind(animalId) == "pork" ? 0.16 : 0.05, alpha: 1)
        m.shininess = Species.kind(animalId) == "pork" ? 0.35 : 0.15
        setShader(m, Species.kind(animalId) == "pork" ? nil : coatShader)
    }

    static func setTexture(_ m: SCNMaterial, _ img: UIImage?, scale: Float, fallback: UIColor,
                           normal: UIImage? = nil, bump: CGFloat = 0.7) {
        if let img {
            m.diffuse.contents = img
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(scale, scale, 1)
            m.diffuse.mipFilter = .linear
        } else {
            m.diffuse.contents = fallback
            m.diffuse.contentsTransform = SCNMatrix4Identity
        }
        if let normal, img != nil {
            m.normal.contents = normal
            m.normal.wrapS = .repeat
            m.normal.wrapT = .repeat
            m.normal.contentsTransform = SCNMatrix4MakeScale(scale, scale, 1)
            m.normal.mipFilter = .linear
            m.normal.intensity = bump
        } else {
            m.normal.contents = nil
        }
    }

    private static func fatNormal(_ animalId: String) -> UIImage? {
        Species.kind(animalId) == "chicken" ? TextureLibrary.normal("chicken_skin") : TextureLibrary.normal(TextureLibrary.fatName(animalId))
    }

    /// Bump for the outside of a dressed carcass (fat cap, rind or skin).
    private static func outerNormal(_ animalId: String) -> UIImage? {
        switch Species.kind(animalId) {
        case "pork": return TextureLibrary.normal("pork_rind")
        case "chicken": return TextureLibrary.normal("chicken_skin")
        case "deer": return nil
        default: return TextureLibrary.normal(TextureLibrary.fatName(animalId))
        }
    }

    private static func configure(_ m: SCNMaterial, element i: Int, node: PartNode, look: ModelLook,
                                  animalId: String, primitive: Bool) {
        m.lightingModel = .blinn
        m.isDoubleSided = true
        m.normal.contents = nil
        setShader(m, nil)
        // primitives (spheres/cones) have 0..1 UVs; generated meshes use metres
        let meatScale: Float = primitive ? 2 : 5
        let skinScale: Float = primitive ? 3 : 6
        // cut faces and bone use the close-up (steak-scale) textures at the close-up's scale
        let faceScale: Float = primitive ? 2 : 6
        let boneScale: Float = primitive ? 3 : 8

        if look == .chart {
            m.diffuse.contents = i == 0 ? node.baseColor
                : i == 2 ? node.baseColor.mixed(with: UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1), amount: 0.6)
                : SceneBuilder.cutFaceColor(node.baseColor)
            m.diffuse.contentsTransform = SCNMatrix4Identity
            m.specular.contents = UIColor(white: i == 0 ? 0.25 : 0.1, alpha: 1)
            m.shininess = 0.25
            return
        }

        if node.role == .shape, let decor = decorColor(node.slot, animalId: animalId) {
            m.diffuse.contents = decor
            m.diffuse.contentsTransform = SCNMatrix4Identity
            m.specular.contents = UIColor(white: node.slot == "eye" ? 0.8 : 0.2, alpha: 1)
            m.shininess = node.slot == "eye" ? 0.9 : 0.3
            return
        }

        // wet meat sheen
        m.specular.contents = UIColor(white: 0.32, alpha: 1)
        m.shininess = 0.45

        // fat cap / skin band on cut faces
        if i == 2 {
            if look == .live && node.role != .piece {
                applyCoat(m, animalId: animalId, slot: node.slot, primitive: primitive)
                return
            } else if Species.kind(animalId) == "deer" {
                setTexture(m, TextureLibrary.image("silverskin"), scale: skinScale, fallback: Palette.fat)
            } else {
                setTexture(m, TextureLibrary.fat(animalId), scale: skinScale, fallback: Palette.fat,
                           normal: fatNormal(animalId), bump: 0.3)
            }
            m.specular.contents = UIColor(white: 0.2, alpha: 1)
            return
        }

        switch node.role {
        case .piece:
            switch node.kind {
            case "bone":
                if i == 0 {
                    // outside of the bone
                    setTexture(m, TextureLibrary.boneOuter, scale: boneScale, fallback: Palette.bone,
                               normal: TextureLibrary.normal("bone_outer"), bump: 0.6)
                    m.specular.contents = UIColor(white: 0.14, alpha: 1)
                    m.shininess = 0.3
                } else {
                    // sawn face: spongy bone and marrow, a little wet
                    setTexture(m, TextureLibrary.boneCut(animalId), scale: boneScale, fallback: Palette.bone,
                               normal: TextureLibrary.normal(Species.kind(animalId) == "chicken" ? "bone_cut_chicken" : "bone_cut"), bump: 0.8)
                    m.specular.contents = UIColor(white: 0.24, alpha: 1)
                    m.shininess = 0.4
                }
            case "fat":
                setTexture(m, TextureLibrary.fat(animalId), scale: skinScale, fallback: Palette.fat,
                           normal: fatNormal(animalId), bump: 0.3)
                m.specular.contents = UIColor(white: 0.22, alpha: 1)
            default:
                if i == 0 && node.outerIsSurface {
                    setTexture(m, TextureLibrary.carcassOuter(animalId), scale: skinScale, fallback: Palette.fat,
                               normal: outerNormal(animalId), bump: 0.3)
                } else if i == 0 {
                    // the muscle's own outside, where it was seamed away from its neighbours
                    setTexture(m, TextureLibrary.muscleOuter(animalId, node.texLevel), scale: meatScale, fallback: Palette.core)
                    m.specular.contents = UIColor(white: 0.4, alpha: 1)
                    m.shininess = 0.55
                } else {
                    // belly layers read better a little wider than the steak-scale faces
                    setTexture(m, TextureLibrary.cutFace(animalId, node.texLevel),
                               scale: node.texLevel == "belly" ? faceScale * 0.7 : faceScale, fallback: Palette.core)
                }
            }
        case .region:
            if node.isInternalPart {
                if i == 0 {
                    setTexture(m, TextureLibrary.muscleOuter(animalId, "lean"), scale: meatScale, fallback: Palette.core)
                } else {
                    setTexture(m, TextureLibrary.cutFace(animalId, "lean"), scale: faceScale, fallback: Palette.core)
                }
            } else if look == .live && (i == 0 ? node.outerIsSurface : true) {
                // live animal: coat everywhere, including the seams between cuts
                applyCoat(m, animalId: animalId, slot: node.slot, primitive: primitive)
            } else if i == 0 && node.outerIsSurface {
                // lean, hard-working areas (legs, round) show red meat under thin fat on a real carcass
                let lean = node.texLevel == "lean" && (Species.kind(animalId) == "beef" || Species.kind(animalId) == "lamb")
                setTexture(m, lean ? TextureLibrary.carcassLean(animalId) : TextureLibrary.carcassOuter(animalId),
                           scale: lean ? skinScale * 0.6 : skinScale, fallback: Palette.fat,
                           normal: outerNormal(animalId), bump: 0.25)
            } else if i == 0 {
                setTexture(m, TextureLibrary.muscleOuter(animalId, node.texLevel), scale: meatScale, fallback: Palette.core)
            } else {
                setTexture(m, TextureLibrary.cutFace(animalId, node.texLevel), scale: faceScale, fallback: Palette.core)
            }
        case .shape:
            if look == .live {
                applyCoat(m, animalId: animalId, slot: node.slot, primitive: primitive)
            } else {
                setTexture(m, TextureLibrary.carcassOuter(animalId), scale: skinScale, fallback: Palette.fat)
            }
        }
    }
}
