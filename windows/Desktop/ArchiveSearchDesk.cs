using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

internal sealed record ArchiveResult(ArchivedBook Book,int? MatchPage,string Snippet)
    : ArchivedBook(Book.Id,Book.Title,Book.Month,Book.Agency,Book.Pages,Book.Number);

public partial class MainWindow
{
    void BindArchiveSearch(DockPanel dock,List<ArchivedBook> entries,ComboBox picker,TextBox search,DataGrid list,TextBlock hint,ResultFeedback feedback)
    {
        var root=Path.Combine(store.Root,"LocalSearch");
        var revision=store.Active;
        var matchColumn=list.Columns.OfType<DataGridTextColumn>().Single(c=>c.Header as string=="الصفحة المطابقة");
        var snippetColumn=list.Columns.OfType<DataGridTextColumn>().Single(c=>c.Header as string=="من نص الصفحة");
        var lifetime=new CancellationTokenSource();
        var token=lifetime.Token;
        var ready=new Dictionary<Guid,string>();
        var hits=new List<ArchivePageIndex.Hit>();
        var timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(180)};
        CancellationTokenSource? pending=null;
        string progress="",failure="";
        int failures=0;
        bool searching=false;
        void Draw(){
            var term=Arabic.Match(search.Text);
            var month=picker.SelectedIndex==0?null:picker.SelectedItem as string;
            var rows=new List<ArchiveResult>();
            var byBook=hits.ToLookup(h=>h.Id);
            foreach(var book in entries){
                if(month!=null && book.Month!=month)continue;
                var matched=byBook[book.Id].Where(h=>ready.GetValueOrDefault(book.Id)==h.Digest).ToArray();
                if(term.Length!=0 && matched.Length>0)
                    rows.AddRange(matched.Select(h=>new ArchiveResult(book,h.Page,h.Snippet)));
                else if(term.Length==0 || Arabic.Match(book.Title+" "+book.Month+" "+book.Agency+" "+book.Number).Contains(term))
                    rows.Add(new(book,null,""));
            }
            snippetColumn.Visibility=matchColumn.Visibility=term.Length==0?Visibility.Collapsed:Visibility.Visible;
            if(list.ItemsSource is not List<ArchiveResult> previous || !rows.SequenceEqual(previous)){
                var selection=list.SelectedItem as ArchiveResult;
                list.ItemsSource=rows;
                if(selection!=null)list.SelectedItem=rows.FirstOrDefault(r=>r.Id==selection.Id && r.MatchPage==selection.MatchPage);
            }
            bool waiting=searching || progress.Length>0;
            string state="";
            if(term.Length>0 && rows.Count==0)
                state=waiting?"جارٍ البحث…":failure.Length>0?"تعذّر إكمال البحث":"لا توجد نتائج";
            feedback(state,state.Length>0 && waiting);
            string count=term.Length==0
                ? entries.Count==0?"اسحب صور JPG أو ملف PDF هنا لإضافة كتاب.":$"{rows.Count} كتاب محفوظ"
                : rows.Count>0?$"عدد النتائج {rows.Count}":"";
            hint.Text=string.Join("　·　",new[]{count,progress,failure}.Where(s=>s.Length>0));
        }
        void QueueSearch(){
            if(search.Text.Trim().Length==0)return;
            searching=true;
            if(!timer.IsEnabled)timer.Start();
        }
        timer.Tick+=async (_,_)=>{
            timer.Stop();
            pending?.Cancel();
            using var request=CancellationTokenSource.CreateLinkedTokenSource(token);
            pending=request;
            var term=ArchivePageIndex.Fold(search.Text);
            try{
                var found=await Task.Run(()=>{using var index=new ArchivePageIndex(root);return index.Search(term,request.Token);},request.Token);
                if(!request.IsCancellationRequested && term==ArchivePageIndex.Fold(search.Text)){hits=found;searching=false;Draw();}
            }catch(OperationCanceledException){}
            catch(Exception ex){if(!request.IsCancellationRequested){failure="تعذّر البحث: "+ex.Message;searching=false;Draw();}}
            finally{if(pending==request)pending=null;}
        };
        search.TextChanged+=(_,_)=>{pending?.Cancel();hits.Clear();searching=search.Text.Trim().Length>0;Draw();QueueSearch();};
        picker.SelectionChanged+=(_,_)=>Draw();
        dock.Unloaded+=(_,_)=>{lifetime.Cancel();timer.Stop();};
        dock.Loaded+=async (_,_)=>{
            try{
                await Task.Run(async ()=>{
                    using var index=new ArchivePageIndex(root);
                    index.Prune(entries.Select(b=>b.Id).ToHashSet());
                    foreach(var book in entries){
                        token.ThrowIfCancellationRequested();
                        if(store.Active!=revision)return;
                        try{
                            var bytes=store.ReadBook(book);
                            string digest=await index.Prepare(book,bytes,token,(n,count)=>{
                                Dispatcher.InvokeAsync(()=>{if(!token.IsCancellationRequested)hint.Text=$"فهرسة {book.Title} · الصفحة {n} من {count}";});
                            });
                            await Dispatcher.InvokeAsync(()=>{
                                if(token.IsCancellationRequested || store.Active!=revision)return;
                                ready[book.Id]=digest;QueueSearch();
                            });
                        }catch(Exception ex) when(ex is not OperationCanceledException){
                            await Dispatcher.InvokeAsync(()=>{failures++;failure=$"تعذّرت فهرسة {failures} كتاب · {book.Title}: {ex.Message}";});
                        }
                    }
                },token);
            }catch(OperationCanceledException){}
            catch(Exception ex){failure="تعذّرت فهرسة الأرشيف: "+ex.Message;}
            if(!token.IsCancellationRequested){progress="";QueueSearch();Draw();}
        };
        progress=entries.Count>0?"جارٍ تجهيز فهرس الصفحات…":"";
        Draw();
    }
}
