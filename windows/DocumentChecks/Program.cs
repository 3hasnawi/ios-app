using System.IO;
using System.Windows;
using System.Windows.Media.Imaging;
using AnbarPayroll.Desktop;
using SkiaSharp;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

internal static class Program
{
    static void Check(bool value,string label){if(!value)throw new InvalidDataException(label);Console.WriteLine("PASS "+label);}

    [STAThread]
    static void Main(string[] args){
        if(args is ["--identity-ui",var idData,var idShots]){ GlassChecks.Run(idData,idShots,identity:true);return; }
        if(args is ["--trust-ui",var trustData,var trustShots]){ GlassChecks.Run(trustData,trustShots,trust:true);return; }
        if(args is ["--employee-amounts",var cutsData,var cutsShots]){ GlassChecks.Run(cutsData,cutsShots,employeeAmounts:true);return; }
        if(args is ["--agency-groups",var agencyData,var agencyShots]){ GlassChecks.Run(agencyData,agencyShots,agencyGroups:true);return; }
        if(args is ["--audit-groups",var auditData,var auditShots]){ GlassChecks.Run(auditData,auditShots,auditGroups:true);return; }
        if(args is ["--bank-settings",var bankData,var bankShots]){ GlassChecks.Run(bankData,bankShots,bankSettings:true);return; }
        if(args is ["--treasury-preview",var payroll]){ FlyoutGallery.Run(payroll,renderDirectly:true,treasuryOnly:true);return; }
        if(args is ["--search-focus",var focusInput,var focusOutput]){ GlassChecks.Run(focusInput,focusOutput,focus:true);return; }
        if(args is ["--refund-ui",var inputs,var destination]){ GlassChecks.Run(inputs,destination,refunds:true);return; }
        if(args is ["--command-rows",var sourceRows,var rowShots]){ GlassChecks.Run(sourceRows,rowShots,rows:true);return; }
        if(args is ["--glass",var samples,var shots]){ GlassChecks.Run(samples,shots);return; }
        if(args is ["--contract-search"]){ ContractSearchChecks.Run();return; }
        if(args is ["--adasa",var sample,var query]){ AdasaProbe.Run(sample,query); return; }
        if(args is ["--glass-flyouts",var data]){ FlyoutGallery.Run(data,renderDirectly:true);return; }
        if(args is ["--flyout-gallery",var fixtures]){ FlyoutGallery.Run(fixtures); return; }
        if(args is ["--wifi-import",var incoming]){ FlyoutGallery.CheckQuickPairing(incoming,upload:false);return; }
        if(args is ["--wifi-pairing",var fixture]){ FlyoutGallery.CheckQuickPairing(fixture); return; }
        if(args is ["--flyouts"]){ FlyoutChecks.Run(); return; }
        if(args is ["--sf-arabic"]){ SfArabicChecks.Run(); return; }
        if(args is ["--text-sizes",var sizeData,var sizeShots]){ GlassChecks.Run(sizeData,sizeShots,sizes:true);return; }
        try { RunDocumentChecks(args.Single()); }
        finally {
            if (Application.Current is {} app && !app.Dispatcher.HasShutdownStarted) {
                // The test creates real WPF windows. Give their dispatcher the same shutdown cycle as the application.
                app.Dispatcher.InvokeAsync(()=>app.Shutdown());
                app.Run();
            }
        }
    }

    static void RunDocumentChecks(string folder){
        InterfaceChecks.Run();
        Directory.CreateDirectory(folder);
        // Exercise the same CPU raster and OCR paths as the archive.
        Task.Run(async ()=>{
            using var index=new ArchivePageIndex(Path.Combine(folder,"page-search"));
            var id=Guid.NewGuid();
            var book=new AnbarPayroll.ArchivedBook(id,"Scan 001","2026","",2);
            var bytes=File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory,"mixed.pdf"));
            using(var rendered=new ArchiveRasterDocument(bytes)){
                using var thumbnail=SKBitmap.Decode(rendered.Render(1,default,180));
                Check(thumbnail.Width==127 && thumbnail.Height==180,"archive thumbnail preserves page proportions");
                try{rendered.Render(1,new CancellationToken(true));throw new InvalidOperationException("cancelled render completed");}
                catch(OperationCanceledException){}
                var png=rendered.Render(1,default);
                using var reader=new ArchivePageReader();
                using var bitmap=SKBitmap.Decode(png);
                var region=new Tesseract.Rect(214*bitmap.Width/595,131*bitmap.Height/842,
                    65*bitmap.Width/595,29*bitmap.Height/842);
                string copied=reader.ReadRegion(png,region);
                Check(copied=="9375",$"copy just the selected scanned book number ({bitmap.Width}x{bitmap.Height}, {region}, '{copied}')");
            }
            var digest=await index.Prepare(book,bytes,default,(_,_)=>{});
            void Page(string query,int page)=>Check(index.Search(ArchivePageIndex.Fold(query),default)
                .Any(h=>h.Id==id && h.Digest==digest && h.Page==page),"archive page "+page+" · "+query);
            Page("المخصصات",1);Page("٤٨١٦",1);Page("المصارف",2);Page("٩٣٧٥",2);Page("ابي غريب",1);Page("ابي غريب",2);
            Page("2345678.90",1);Page("٢٬٣٤٥٬٦٧٨٫٩٠",1);Page("2.345.678٫90",1);
            Check(index.Search("234567890",default).Count==0,"fractional digits stay separate from the integer amount");
            Check(index.Search("غيرموجود",default).Count==0,"unknown archive term");
            await index.Prepare(book,bytes,default,(_,_)=>throw new Exception("Repeated OCR on cached book"));
            using(var original=PdfDocument.Open(bytes)){
                var single=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
                single.AddPage(original,1);
                var changed=await index.Prepare(book with{Pages=1},single.Build(),default,(_,_)=>{});
                Check(changed!=digest && index.Search("9375",default).Count==0 && index.Search("4816",default).Single().Page==1,
                    "replaced PDF invalidates scanned text for the same book id");
            }
            index.Prune([]);
            Check(index.Search("4816",default).Count==0,"deleted archive text removed");
        }).GetAwaiter().GetResult();
        const string month="تشرين الثاني 2026";
        A.Employee employee=new(month,"نور الاختبار","موظف","قسم تجريبي",15000,null,null,null);
        var line=new A.Deduction(month,employee.Name,"جهة تجريبية",250,"ملاحظة تجريبية",employee.Rank);
        var stopped=line with{Amount=null,Note="⟦حالة الاستقطاع:موقوف⟧"};
        BitmapSource Render(params A.Deduction[] lines)=>PayslipImage.Render(new(month,[employee],lines));
        static byte[] Bytes(BitmapSource image){
            var data=new byte[image.PixelWidth*image.PixelHeight*4];image.CopyPixels(data,image.PixelWidth*4,0);return data;
        }
        var slip=Render(line);var pixels=Bytes(slip);
        Check(slip.PixelWidth==1170 && slip.PixelHeight>Render().PixelHeight,"full-size payslip with a deduction and total");
        var translucent=pixels.Where((_,i)=>i%4==3).Count(a=>a!=255);
        Check(translucent==0,$"opaque payslip including edges ({translucent} translucent pixels)");

        int headerPixel=4*(10*slip.PixelWidth+10);
        Check(pixels[headerPixel]<100 && pixels[headerPixel+2]<80,"green payslip title band");
        Check(pixels.SequenceEqual(Bytes(Render(line,stopped))),"inactive deduction excluded from the actual image");
        Check(!pixels.SequenceEqual(Bytes(Render(line with{Amount=1250}))),"amount changes the exported image");
        var changedNet=Bytes(PayslipImage.Render(new(month,[employee with{Net=35000}],[line])));
        int stride=4*slip.PixelWidth;
        int headerBytes=stride*Enumerable.Range(0,slip.PixelHeight).First(y=>pixels[y*stride+40]>240);
        Check(!pixels.AsSpan(0,headerBytes).SequenceEqual(changedNet.AsSpan(0,headerBytes)) &&
            pixels.AsSpan(headerBytes).SequenceEqual(changedNet.AsSpan(headerBytes)),
            "net salary changes in the green header only");
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(slip));
        using(var output=File.Create(Path.Combine(folder,"payslip.png")))encoder.Save(output);
        var names=new[]{"أحمد سامر محمود","باسم علي حسن","حسن فاضل ناصر","خالد سعد كريم","رائد عماد علي","سامي كاظم حسن","عادل حامد سالم","علي حسن ناصر","محمد ناصر علي","مصطفى سعد سالم","نزار حامد فاضل","يوسف سامر كريم"};
        var rows=names.Select((name,i)=>new[]{(i+1).ToString(),i%2==0?"مفوض":"شرطي",name,"","قسم تجريبي"}).ToArray();
        var general=new A.ReportSheet(A.ReportSheet.DefaultHeader,"قائمة أسماء ورواتب تجريبية",
            [new("ت",5,A.ReportColumnKind.Serial),new("الرتبة",11,A.ReportColumnKind.Text),
             new("الاسم الكامل",34,A.ReportColumnKind.Text),new("المبلغ",14,A.ReportColumnKind.Amount),
             new("محل العمل",30,A.ReportColumnKind.Text)],rows,names.Select((_,i)=>473000m+i*10000m).ToArray()).Fitted();
        var fonts=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        var assets=new A.ReportAssets(File.ReadAllBytes(Path.Combine(fonts,"arial.ttf")),File.ReadAllBytes(Path.Combine(fonts,"arialbd.ttf")),null);
        File.WriteAllBytes(Path.Combine(folder,"general-report.pdf"),A.ReportPdf.Generate([general],assets,DateTime.UnixEpoch));

        static byte[] Page(int w,int h){
            using var bitmap=new SKBitmap(w,h);bitmap.Erase(SKColors.Green);
            using var image=SKImage.FromBitmap(bitmap);using var encoded=image.Encode(SKEncodedImageFormat.Png,100);return encoded.ToArray();
        }
        var portrait=Page(120,160);var landscape=Page(160,120);
        var pages=new Queue<byte[]>([portrait,landscape,portrait,landscape,landscape,portrait]);
        var pdf=ArchiveScanner.Scan(pages.Dequeue,()=>pages.Count>0?MessageBoxResult.Yes:MessageBoxResult.No)!;
        using(var doc=PdfDocument.Open(pdf)){
            Check(doc.GetPages().Select(p=>p.Height>p.Width).SequenceEqual(new[]{true,false,true,false,false,true}),
                "six scanned pages in acquisition order in one PDF");
        }
        using(var doc=PdfDocument.Open(ArchiveScanner.Scan(()=>portrait,()=>MessageBoxResult.No)!))Check(doc.NumberOfPages==1,"finish after first page");
        int scanned=0;
        Check(ArchiveScanner.Scan(()=>portrait,()=>++scanned==5?MessageBoxResult.Cancel:MessageBoxResult.Yes)==null,
            "cancel after the fifth scan discards all pages");
        Check(ArchiveScanner.Scan(()=>null,()=>throw new InvalidOperationException())==null,"device cancellation");
    }
}
