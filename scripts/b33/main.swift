// Draw transient fixtures in RAM. No input files, contacts or recognized text in logs.
import Foundation
import AppKit
import CoreText
import CoreImage
import CryptoKit
import ImageIO
import Darwin

func digest(_ data: Data) -> String {
    CryptoKit.SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined()
}
let color = CGColorSpaceCreateDeviceRGB()
let ci = CIContext()
func card(_ i: Int) -> Data {
    let layout = i / 6
    let lang = (i / 2) % 3
    let small = i % 2 == 1
    let width = small ? 810 : 1620
    let height = small ? 500 : 1000
    let g = CGContext(data:nil, width:width, height:height, bitsPerComponent:8, bytesPerRow:0,
                      space:color, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale: CGFloat = small ? 0.5 : 1
    g.scaleBy(x:scale,y:scale)
    let invert = layout == 2
    g.setFillColor(gray:invert ? 0.12 : 0.98,alpha:1)
    g.fill(CGRect(x:0,y:0,width:1620,height:1000))
    func printLine(_ s:String, _ x:CGFloat, _ y:CGFloat, _ size:CGFloat, _ maxWidth:CGFloat) {
        let c = NSColor(white:invert ? 0.95 : (small ? 0.39 : 0.1),alpha:1)
        let font = size > 60 ? NSFont.boldSystemFont(ofSize:size) : NSFont.systemFont(ofSize:size)
        let value = NSAttributedString(string:s,attributes:[.font:font,.foregroundColor:c])
        let line = CTLineCreateWithAttributedString(value)
        let length = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
        let factor = min(1,maxWidth/max(1,length))
        g.saveGState()
        g.translateBy(x:x,y:1000-y)
        g.scaleBy(x:factor,y:factor)
        g.textMatrix = .identity
        g.textPosition = .zero
        CTLineDraw(line,g)
        g.restoreGState()
    }
    let en = lang == 1
    let zh = lang == 0
    let code = String(format:"%02d",i+1)
    let root = ["Ivory","Vale","Coral","Mesa","Moss","Lake"][i % 6]
    let names = Array("岚舟桃溪桐泉芷叶松平荷溪澄夏菱羽禾汀")
    let first = ["Tara","Nora","Eden","Leon","Vida","Joel"][i%6]
    let last = ["Lowe","Shaw","Mills"][layout]
    let surname = ["卢","许","顾"][layout]
    let name = en ? first+" "+last : surname+"清"+String(names[i])
    let company = en ? root+" Grove" : "云岑"+code+"设计有限公司"
    let title = zh ? "产品经理" : "Product Manager"
    let headers = en ? [company,"MG",name,title] : [name,company,title]
    var details = [
        (zh ? "手机 " : "Mobile: ")+"202-555-01"+code,
        (zh ? "邮箱 " : "Email: ")+"lab"+code+(en ? "@"+root.lowercased()+"grove.example.net" : "@example.net"),
        (zh ? "电话 " : "Tel: ")+"212-555-01"+code
    ]
    if en { details.append("www."+root.lowercased()+"grove.example.net") }
    else if i % 3 != 0 { details.append("www."+root.lowercased()+code+".example.org") }
    if i % 3 == 0 { details.append((zh ? "传真 " : "Fax: ")+"415-555-01"+code) }
    if !en && i % 2 == 0 { details.append((zh ? "邮箱 " : "Email: ")+"ops"+code+"@example.org") }
    if layout==1 {
        for (j,s) in headers.enumerated() {
            printLine(s,80,CGFloat(310+125*j),j==0 ? 85 : 48,590)
        }
        for (j,s) in details.enumerated() { printLine(s,735,CGFloat(225+118*j),48,820) }
    } else {
        let contents = invert ? details+headers : headers+details
        for (j,s) in contents.enumerated() {
            printLine(s,105,CGFloat(119+111*j),s==name ? 73 : 49,1400)
        }
    }
    let image = CIImage(cgImage:g.makeImage()!)
    return ci.jpegRepresentation(of:image,colorSpace:color,options:[:])!
}
struct Outcome: Encodable {
    let number: Int
    let pixels: String
    let status: String
    let lineCount: Int
    let languages: [String]
    let values: [String:[String]]
    let warnings: [String:[String]]
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
let bin = URL(fileURLWithPath: CommandLine.arguments[1])
func measure(_ evidence: OCRRawEvidence, _ n: Int, _ pixelDigest: String) throws {
    var values=[String:[String]]()
    var warnings=[String:[String]]()
    let count=evidence.lines.count
    let languages=evidence.configuration.effectiveLanguages
    var status=count == 0 ? "empty" : "extractError"
            if count>0 {
                let data=try FieldExtractor(layoutMode:.full).extractWithDiagnostics(evidence).extraction
                let draft=VerificationDraft(extraction:data)
                for k in ContactFieldKey.allCases {
                    let texts=data.texts(k).map { TextNormalization.comparison($0,for:k) }.filter { !$0.isEmpty }
                    values[k.rawValue]=texts.map { digest(Data($0.utf8)) }.sorted()
                    let flags=draft.fields.first { $0.key==k }!.flags.filter { !$0.isResolved }
                    warnings[k.rawValue]=flags.map { f in
                        (f.reason.isEmpty ? "missing" : f.kind.rawValue)+"@"+f.lineIndices.map { String($0) }.joined(separator:",")
                    }
                }
                status="ok"
            }
        let row=Outcome(number:n,pixels:pixelDigest,status:status,lineCount:count,
                        languages:languages,values:values,warnings:warnings)
        let blob=try! encoder.encode(row)
        print("SCORE33 "+String(decoding:blob,as:UTF8.self))
        fflush(stdout)
 }
if CommandLine.arguments.count > 2 {
    for n in 0..<22 {
        let raw=try Data(contentsOf: bin.appendingPathComponent(String(n)))
        let ocr=try JSONDecoder().decode(OCRRawEvidence.self, from: raw)
        try measure(ocr,n,digest(raw))
    }
    exit(0)
}
let recognizer = VisionTextRecognizer()
let source = try Data(contentsOf:URL(fileURLWithPath:"CamCardUITests/Fixtures/B22ContactCard.png"))
let rotations: [CGImagePropertyOrientation] = [.up,.right,.down,.left]
func probe(_ n:Int) {
    if n==22 { exit(0) }
    let image:Data
    if n<18 { image=card(n) }
    else {
        let base=CIImage(data:source)!.oriented(rotations[n-18])
        image=ci.jpegRepresentation(of:base,colorSpace:color,options:[:])!
    }
    let id=UUID()
    let request=OCRRequest(sessionID:id,imageData:image,settings:.chineseEnglishAccurate)
    _=recognizer.recognize(request) { result in
        do {
            let output=try result.get()
            let evidence=OCRRawEvidence(sessionID:id,configuration:output.configuration,
                durationMilliseconds:output.durationMilliseconds,lines:output.lines,recognizedAt:Date())
            let bytes=try encoder.encode(evidence)
            try bytes.write(to: bin.appendingPathComponent(String(n)))
            print("IMAGE33 \(n) \(digest(image))")
            try measure(evidence,n,digest(bytes))
        } catch { print("vision failure",error);exit(1) }
        DispatchQueue.main.async { probe(n+1) }
    }
}
probe(0)
dispatchMain()
