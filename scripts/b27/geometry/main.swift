// macOS-only diagnostic. No app or test target imports this file.
import Foundation
import CoreImage
import CryptoKit
import Darwin

let names = ["front", "perspective", "rotate", "dark", "light", "shadow", "occlusion", "desk", "full"]
let source = try Data(contentsOf: URL(fileURLWithPath: "CamCardUITests/Fixtures/B22ContactCard.png"))
func digest(_ d: Data) -> String { CryptoKit.SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
guard let fixture = CIImage(data: source) else { fatalError("bad fixture") }
let context = CIContext()
let detector = VisionCardDetector()
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let cs = CGColorSpaceCreateDeviceRGB()
struct Sample: Encodable {
    let group: String
    let variant: Int
    let sourceSHA, inputSHA, processedSHA: String
    let width, height, outputBytes: Int
    let expected: [[Double]]
    let actual: [[Double]]?
    let error: String?
}

func scene(_ group: String, _ v: Int) -> (CIImage, [[Double]]) {
    let j = CGFloat(v)
    let w: CGFloat = group == "full" ? 1050 + 225*j : 1600
    let h: CGFloat = group == "full" ? w*2/3 : 1200
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    let cw: CGFloat = group == "full" ? w : 960 + j*72
    let ch = cw*2/3
    let angles: [CGFloat] = [3, -5, 8]
    let angle: CGFloat = group == "rotate" ? angles[v] * .pi / 180 : 0
    let dx: CGFloat = group == "full" ? 0 : (j-1)*35
    let dy: CGFloat = group == "full" ? 0 : (1-j)*24
    var xy = [CGPoint]()
    for (side,vertical) in [(-1,-1),(1,-1),(1,1),(-1,1)] {
        var x = cw * CGFloat(side)/2
        var y = ch * CGFloat(vertical)/2
        if group == "perspective" {
            x += CGFloat(side*vertical)*(55+j*22)
            y += CGFloat(side)*(24+j*11)
        }
        let sx = w/2 + dx + x*cos(angle) - y*sin(angle)
        let sy = h/2 + dy + x*sin(angle) + y*cos(angle)
        xy.append(CGPoint(x:sx, y:sy))
    }
    // Coordinates in this file are top-left. CI uses bottom-left.
    func ci(_ i: Int) -> CIVector { CIVector(x:xy[i].x, y:h-xy[i].y) }
    let grey: CGFloat = group == "dark" ? 0.03+0.04*j : (group == "light" ? 0.81+0.055*j : 0.43)
    func tile(_ r: CGRect, _ g: CGFloat, _ a: CGFloat = 1) -> CIImage {
        CIImage(color:CIColor(red:g, green:g, blue:g, alpha:a)).cropped(to:r)
    }
    var background = tile(bounds,grey)
    if group == "desk" {
        for i in 0..<22 {
            let x = CGFloat((i*293+v*111)%1600)
            let y = CGFloat((i*181+v*13)%1200)
            let box = CGRect(x:x-120,y:y-60,width:210,height:140)
            background = tile(box,CGFloat((i*7)%13)/14).composited(over:background)
        }
    }
    let card = fixture.applyingFilter("CIPerspectiveTransform", parameters:[
        "inputTopLeft":ci(0),"inputTopRight":ci(1),"inputBottomRight":ci(2),"inputBottomLeft":ci(3)])
    var frame = card.composited(over:background)
    if group == "shadow" {
        let band = CGRect(x:w/2+j*52, y:0, width:420, height:h)
        let blurred = tile(band,0,0.26+0.11*j).applyingGaussianBlur(sigma:24)
        frame = blurred.composited(over:frame)
    }
    if group == "occlusion" {
        let occluder = CGRect(x:xy[1].x-68-j*21, y:h/2-128+j*85, width:265, height:140+j*20)
        frame = tile(occluder,0.16).composited(over:frame)
    }
    return (frame.cropped(to:bounds),xy.map{ [Double($0.x/w),Double($0.y/h)] })
}

var rows = [Sample]()
func run(_ i: Int) {
    if i == names.count*3 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try! encoder.encode(rows).write(to:output.appendingPathComponent("samples.json"),options:.atomic)
        exit(0)
    }
    let group = names[i/3], v = i%3
    let (frame, truth) = scene(group,v)
    guard let png = context.pngRepresentation(of:frame,format:.RGBA8,colorSpace:cs) else { fatalError("render") }
    let width = Int(frame.extent.width), height = Int(frame.extent.height)
    let input = RectifiableImage(encodedData:png, exifOrientation:.up, pixelWidth:width, pixelHeight:height)
    let request = RectifyRequest(image:input)
    let key = "\(group)-\(v)"
    try! png.write(to:output.appendingPathComponent(key+".png"))
    detector.detect(in: request) { outcome in
        var quad: CardQuad?
        var issue: String?
        do { quad = try outcome.get() } catch { issue = String(describing:error) }
        let data: Data
        do { data = try CoreImageRectifier().rectify(request,quad:quad) }
        catch { fatalError("rectify \(key) \(error)") }
        try! data.write(to:output.appendingPathComponent(key+".jpg"))
        let actual = quad?.points.map { [$0.x, $0.y] }
        rows.append(Sample(group:group, variant:v, sourceSHA:digest(source), inputSHA:digest(png),
                           processedSHA:digest(data), width:width, height:height, outputBytes:data.count,
                           expected:truth, actual:actual, error:issue))
        print(key,actual == nil ? "fallback" : "detected",data.count)
        DispatchQueue.main.async { run(i+1) }
    }
}
DispatchQueue.main.async { run(0) }
dispatchMain()
