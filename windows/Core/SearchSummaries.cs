using System.IO.Compression;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store
{
    static void LoadSearchSummaries(SqliteConnection db,List<SearchResult> hits,string? month,CancellationToken token)
    {
        var positions=hits.Select((hit,i)=>(key:A.PersonProfiles.Key(hit.Name),i)).ToDictionary(p=>p.key,p=>p.i);
        using var cmd=db.CreateCommand();
        var names=new List<string>();
        foreach(string key in positions.Keys){
            string parameter="$p"+names.Count;
            cmd.Parameters.AddWithValue(parameter,key);names.Add(parameter);
        }
        string keys=string.Join(",",names);
        // Prefer the working month, then the newest available payroll. Equal names in the same month can be ambiguous.
        cmd.Parameters.AddWithValue("$month",month??"");
        cmd.CommandText=$"""
            WITH payroll AS (
                SELECT profile_key(p.person) AS person,p.info,
                       dense_rank() OVER (PARTITION BY profile_key(p.person)
                           ORDER BY (p.month=$month) DESC,m.key DESC) AS priority
                FROM people p JOIN months m ON m.name=p.month
                WHERE p.kind='راتب' AND profile_key(p.person) IN ({keys})
            )
            SELECT person,min(info) FROM payroll WHERE priority=1 GROUP BY person HAVING count(DISTINCT info)=1
            """;
        using(var rows=cmd.ExecuteReader())while(rows.Read()){
            token.ThrowIfCancellationRequested();
            int i=positions[rows.GetString(0)];var job=rows.GetString(1).Split(" · ",2);
            hits[i]=hits[i] with{Rank=job[0],Workplace=job.ElementAtOrDefault(1)??""};
        }
        var staffSeen=new HashSet<int>();
        cmd.CommandText=$"SELECT person,kind,payload FROM profile_rows WHERE person IN ({keys}) AND kind IN ('staff','trust')";
        using var profiles=cmd.ExecuteReader();
        while(profiles.Read()){
            token.ThrowIfCancellationRequested();
            int i=positions[profiles.GetString(0)];var hit=hits[i];
            using var payload=new BrotliStream(profiles.GetStream(2),CompressionMode.Decompress);
            if(profiles.GetString(1)=="trust"){
                var entry=JsonSerializer.Deserialize<A.SalaryTrustEntry>(payload,IosJson)!;
                hits[i]=hit with{OutstandingTrust=(hit.OutstandingTrust??0)+(entry.ReviewPending?0:A.SalaryTrust.Remaining(entry)),
                    TrustPaid=hit.TrustPaid+A.SalaryTrust.Paid(entry),TrustMonths=hit.TrustMonths+1,
                    TrustForReview=hit.TrustForReview+(entry.ReviewPending?entry.Amount:0)};
            }else if(staffSeen.Add(i)){
                var member=JsonSerializer.Deserialize<A.StaffMember>(payload,IosJson)!;
                var facts=A.StaffProfileFacts.Read(member);
                hits[i]=hit with{Mother=facts.Mother,Status=facts.Status,StatusDate=facts.Date,HighlightStatus=facts.HighlightStatus,
                    Rank=member.Rank.Length>0?member.Rank:hit.Rank,Workplace=facts.Workplace.Length>0?facts.Workplace:hit.Workplace};
            }else{
                hits[i]=hit with{Mother="",Status="أكثر من سجل ملاك",HighlightStatus=false,StatusDate="",Rank="",Workplace=""};
            }
        }
    }
}
