import SwiftUI
import ImageIO
import UIKit

private enum ArtworkCache {
    static let images:NSCache<NSString,UIImage> = {
        let cache=NSCache<NSString,UIImage>();cache.totalCostLimit=24*1024*1024;return cache
    }()
    static func thumbnail(path:String,pixels:Int)->UIImage?{
        let key=(path+"@"+String(pixels)) as NSString
        if let image=images.object(forKey:key){return image}
        let url=path.hasPrefix("/") ? URL(fileURLWithPath:path) : URL(string:path)
        guard let url,url.isFileURL,let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:pixels]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return nil}
        let image=UIImage(cgImage:cg);images.setObject(image,forKey:key,cost:cg.bytesPerRow*cg.height)
        return image
    }
}
struct AlbumArtwork: View {
    let path:String?
    var size:CGFloat=60
    @State private var local:UIImage?
    @State private var loadedPath:String?
    var body:some View {
        Group {
            if let path,path.hasPrefix("https://"),let url=URL(string:path){
                AsyncImage(url:url){image in image.resizable().scaledToFill()}placeholder:{placeholder}
            } else if loadedPath==path,let local {Image(uiImage:local).resizable().scaledToFill()}
            else{placeholder}
        }.frame(width:size,height:size)
        .clipShape(RoundedRectangle(cornerRadius:size>100 ? 18:8))
        .task(id:(path ?? "")+String(size>100)){
            guard let path,!path.hasPrefix("https://") else{local=nil;return}
            let px=size>100 ? 900:160
            let image=await Task.detached(priority:.utility){ArtworkCache.thumbnail(path:path,pixels:px)}.value
            guard !Task.isCancelled else{return}
            local=image;loadedPath=path
        }
    }
    private var placeholder:some View {ZStack{Theme.card;Image(systemName:"music.note").font(.system(size:size*0.35)).foregroundStyle(Theme.textMuted)}}
}
/// A tiny thumbnail yields a stable color field. The gradient never reads the audio signal.
struct LyricsBackdrop: View {
    let path:String?
    @State private var tint=Color.black
    var body:some View {
        LinearGradient(colors:[tint.opacity(0.65),.black.opacity(0.92),.black],startPoint:.topLeading,endPoint:.bottomTrailing)
        .ignoresSafeArea().task(id:path) {
            tint = .black
            guard let path,!path.hasPrefix("https://") else{return}
            let image=await Task.detached(priority:.utility){ArtworkCache.thumbnail(path:path,pixels:1)}.value
            guard !Task.isCancelled,let cg=image?.cgImage else{return}
            var bytes=[UInt8](repeating:0,count:4)
            let ok=bytes.withUnsafeMutableBytes{memory -> Bool in
                guard let ctx=CGContext(data:memory.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
                ctx.draw(cg,in:CGRect(x:0,y:0,width:1,height:1));return true
            }
            if ok {tint=Color(red:Double(bytes[0])/255,green:Double(bytes[1])/255,blue:Double(bytes[2])/255)}
        }
    }
}
