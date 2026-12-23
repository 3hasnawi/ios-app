import Vision
import AppKit

extension AdasaReader {
    // Examine the reference field separately: automatic language correction can
    // turn isolated pen strokes into letters or ignore them as punctuation.
    func readInk(_ image:CGImage,lines:[AdasaLine])throws->[AdasaLine]{
        let width=CGFloat(image.width),height=CGFloat(image.height)
        let canvas=CGRect(x:0,y:0,width:width,height:height)
        let anchors=lines.flatMap(\.words).filter{
            $0.rect.midY>height*0.52 && ["العدد","الرقم","عدد","رقم"].contains(AdasaArchiveText.fold($0.text))
        }
        func covered(_ key:String,_ box:CGRect,_ known:[AdasaLine])->Bool{
            known.contains{line in
                line.words.contains{word in
                    let overlap=word.rect.intersection(box)
                    guard !overlap.isNull,overlap.width>min(word.rect.width,box.width)*0.35,
                          overlap.height>min(word.rect.height,box.height)*0.3 else{return false}
                    return line.key.contains(key) || (key.contains(where:{$0.isNumber}) && word.text.contains(where:{$0.isNumber}))
                }
            }
        }
        var regions=[(CGRect,CGRect)]()
        for word in anchors.prefix(2) {
            let h=max(height*0.014,word.rect.height)
            let r=CGRect(x:word.rect.minX-min(h*14,width*0.52),y:word.rect.midY-h*1.04,width:min(h*14,width*0.52)+h*0.25,height:h*2.08).intersection(canvas)
            if r.width>2*h && !regions.contains(where:{$0.0.intersects(r)}) {
                // Stop at the label for blue strokes. Keep the wider legacy crop for black ink.
                let field = CGRect(x:r.minX,y:r.minY,width:word.rect.minX-r.minX,height:r.height)
                regions.append((r.integral,field.integral.intersection(canvas)))
            }
        }
        var additions=[AdasaLine]()
        for (region,field) in regions {
            try Task.checkCancellation()
            let crop=CGRect(x:region.minX,y:height-region.maxY,width:region.width,height:region.height)
            guard let fragment=image.cropping(to:crop),let prepared=Self.darkInk(fragment) else{continue}
            // Preserve primary reads. A single isolated number can precede the
            // existing enlarged crop, with coordinates relative to the same field.
            let inkCrop = CGRect(x:field.minX,y:height-field.maxY,width:field.width,height:field.height)
            if let original = image.cropping(to:inkCrop), let blue = ReferenceInk.blueLayer(original),
               let observations = try? recognizeText(blue,languages:languages,correct:false,minimum:0.06),
               observations.count == 1, let observation = observations.first,
               let first = observation.topCandidates(1).first, first.confidence >= 0.25 {
                let value = first.string.trimmingCharacters(in:.whitespacesAndNewlines)
                let box = observation.boundingBox
                let rect = CGRect(x:field.minX+box.minX*field.width,y:field.minY+box.minY*field.height,
                                  width:field.width*box.width,height:field.height*box.height)
                if (2...12).contains(value.count), value.allSatisfy({$0.isWholeNumber}),
                   !covered(AdasaArchiveText.fold(value),rect,lines+additions) {
                    additions.append(AdasaLine(words:[AdasaWord(text:value,rect:rect)],possible:true))
                    continue
                }
            }
            for lang in [languages,["en-US"]] {
                for observation in try recognizeText(prepared,languages:lang,correct:false,minimum:0.06) {
                    guard let first=observation.topCandidates(1).first,first.confidence>=0.25 else{continue}
                    let box=observation.boundingBox
                    let rect=CGRect(x:region.minX+box.minX*region.width,y:region.minY+box.minY*region.height,width:region.width*box.width,height:region.height*box.height)
                    let value=first.string.trimmingCharacters(in:.whitespacesAndNewlines)
                    let key=AdasaArchiveText.fold(value)
                    guard key.count>=2,key.contains(where:{$0.isNumber}),!key.contains(where:{$0.isLetter}) else{continue}
                    if covered(key,rect,lines+additions){continue}
                    additions.append(AdasaLine(words:[AdasaWord(text:value,rect:rect)],possible:true))
                }
            }
        }
        try Task.checkCancellation()
        let ink=Self.penLayer(image)
        if let ink,let extra=try? vision(ink,variants:false,correct:false){
            for var line in extra where line.key.count>=2{
                let rect=line.words.reduce(CGRect.null){$0.union($1.rect)}
                guard !covered(line.key,rect,lines+additions) else{continue}
                line.possible=true
                additions.append(line)
            }
        }
        guard let arabic=languages.first(where:{$0.hasPrefix("ar")}) else{return additions}
        // Target short, unrecognised handwriting bands, including black ink.
        // Keep the original coordinates for highlights and multi-word searches.
        for source in [ink,image].compactMap({$0}) {
            let isolated = source === ink
            let known = lines+additions
            for band in Self.wordBands(source,known:known).prefix(isolated ? 2:1){
                try Task.checkCancellation()
                let crop=CGRect(x:band.minX,y:height-band.maxY,width:band.width,height:band.height)
                guard let part=source.cropping(to:crop),let enlarged=Self.darkInk(part) else{continue}
                let transform=CGAffineTransform(a:band.width/CGFloat(enlarged.width),b:0,c:0,d:band.height/CGFloat(enlarged.height),tx:band.minX,ty:band.minY)
                guard let extra=try? vision(enlarged,variants:false,undo:transform,correct:true,language:arabic) else{continue}
                for line in extra {
                    let words=line.words.filter {word in
                        let key=AdasaArchiveText.fold(word.text)
                        let letters=key.unicodeScalars.filter{(0x0621...0x064a).contains($0.value)}
                        return letters.count>=2 && !key.contains(where:{$0.isNumber})
                    }
                    guard words.contains(where:{!covered(AdasaArchiveText.fold($0.text),$0.rect,lines+additions)}) else{continue}
                    additions.append(AdasaLine(words:words,possible:true))
                }
            }
        }
        // Keep earlier reads intact. Only retry isolated coloured strokes,
        // never an entire printed page or a numeric reference field.
        if let ink {
            for (degrees,scale) in [(-32.0,0.8),(-12.0,1.0),(-43.0,0.8)] {
                try Task.checkCancellation()
                let extra:[AdasaLine]=autoreleasepool {
                    guard let (page,undo)=Self.rotatedInk(ink,degrees:degrees,scale:scale) else{return []}
                    return (try? vision(page,variants:false,undo:undo,correct:true,language:arabic)) ?? []
                }
                for line in extra {
                    for word in line.words {
                        let key=AdasaArchiveText.fold(word.text)
                        let rect=word.rect.intersection(canvas)
                        guard key.count>=4, key.unicodeScalars.allSatisfy({(0x0621...0x064a).contains($0.value)}),
                              !rect.isEmpty, canvas.contains(CGPoint(x:word.rect.midX,y:word.rect.midY)),
                              !covered(key,rect,lines+additions) else{continue}
                        additions.append(AdasaLine(words:[AdasaWord(text:word.text,rect:rect)],possible:true))
                    }
                }
            }
        }
        return additions
    }

    // Vision reports bottom-left coordinates. Map the expanded, rotated
    // canvas back to the original page for preview and duplicate detection.
    static func rotatedInk(_ image:CGImage,degrees:CGFloat,scale:CGFloat)->(CGImage,CGAffineTransform)?{
        let page=CGRect(x:0,y:0,width:image.width,height:image.height)
        var transform=CGAffineTransform(rotationAngle:degrees * .pi / 180).scaledBy(x:scale,y:scale)
        let bounds=page.applying(transform).integral
        transform.tx = -bounds.minX
        transform.ty = -bounds.minY
        guard let ctx=CGContext(data:nil,width:Int(bounds.width),height:Int(bounds.height),
                                bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceGray(),
                                bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return nil}
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(CGRect(origin:.zero,size:bounds.size))
        ctx.interpolationQuality = .high
        ctx.concatenate(transform)
        ctx.draw(image,in:page)
        guard let result=ctx.makeImage() else{return nil}
        return (result,transform.inverted())
    }

    // Locate likely text lines at thumbnail scale. Skip borders and large fills.
    static func wordBands(_ image:CGImage,known:[AdasaLine])->[CGRect]{
        let scale=min(1,640/Double(max(image.width,image.height)))
        let w=Int(Double(image.width)*scale),h=Int(Double(image.height)*scale)
        guard w>=24,h>=24,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),let p=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return []}
        ctx.interpolationQuality = .high
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let sx=CGFloat(w)/CGFloat(image.width),sy=CGFloat(h)/CGFloat(image.height)
        ctx.setFillColor(gray:1,alpha:1)
        for line in known {
            for word in line.words {
                ctx.fill(word.rect.applying(CGAffineTransform(scaleX:sx,y:sy)).insetBy(dx:-2,dy:-2))
            }
        }
        var bounds=CGRect.null,rows=[CGRect]()
        func finish(){
            defer{bounds = .null}
            if bounds.width>=24,bounds.height>=6,bounds.height<=70,bounds.width>bounds.height*1.25{
                let padded=bounds.insetBy(dx:-7,dy:-5)
                let region=CGRect(x:padded.minX/sx,y:(CGFloat(h)-padded.maxY)/sy,width:padded.width/sx,height:padded.height/sy)
                rows.append(region.integral.intersection(CGRect(x:0,y:0,width:image.width,height:image.height)))
            }
        }
        for y in 2..<(h-2){
            var left=w,right=0,count=0
            for x in 2..<(w-2) where p[y*w+x]<190 {
                left=min(x,left);right=x;count+=1
            }
            if !bounds.isNull && CGFloat(y)>bounds.maxY+3{finish()}
            guard count>=3,count<w/2 else{continue}
            bounds=bounds.union(CGRect(x:left,y:y,width:right-left+1,height:1))
        }
        finish()
        return rows.sorted{$0.width>$1.width}
    }
    // Isolate coloured pen marks on otherwise neutral pages. Do not run a second
    // full-page request on colour photographs, or pages with no coloured ink.
    static func penLayer(_ image:CGImage)->CGImage?{
        let w=image.width,h=image.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),let p=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var count=0
        for j in stride(from:0,to:w*h*4,by:64){
            if Int(max(p[j],p[j+1],p[j+2]))-Int(min(p[j],p[j+1],p[j+2]))>19{count+=1}
        }
        guard count>12,count<w*h/320 else{return nil}
        for j in stride(from:0,to:w*h*4,by:4){
            let delta=Int(max(p[j],p[j+1],p[j+2]))-Int(min(p[j],p[j+1],p[j+2]))
            let tone=UInt8(clamping:255-(delta-10)*9)
            p[j]=tone;p[j+1]=tone;p[j+2]=tone
        }
        return ctx.makeImage()
    }
    static func darkInk(_ image:CGImage)->CGImage?{
        let scale=min(3.0,1700/CGFloat(image.width))
        let w=Int(CGFloat(image.width)*scale),h=Int(CGFloat(image.height)*scale)
        guard w>0,h>0,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),let data=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.interpolationQuality = .high
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        for j in stride(from:0,to:4*w*h,by:4){
            let tone=Int(min(data[j],data[j+1],data[j+2]))
            let v=UInt8(clamping:min((tone-95)*2,255-(Int(data[j+2])-Int(data[j])-10)*9))
            data[j]=v;data[j+1]=v;data[j+2]=v
        }
        return ctx.makeImage()
    }
}
