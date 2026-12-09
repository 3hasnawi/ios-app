package workspace

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"io"
	"os"
	"sort"
)

var deviceSettings = map[string]bool{
	"appAppearance": true, "appLanguage": true, "appNumerals": true, "appTextSize": true, "windowsContentTextLevel": true,
	"homePinnedWorkItems": true, "homeHiddenWorkReports": true, "homePinnedEntityNames": true, "homeHeadlineDeductions": true,
	"homeTileLayout": true, "unifiedRecentSearches": true, "autoBackupEnabled": true, "backupSchedule": true, "bankStatementMonth": true,
}

// النسخ القديمة قد تتضمن تفضيلات الجهاز. ننسخ الأعضاء المضغوطة كما هي حتى لا يتغير محتوى ملفات الرواتب.
func copyWorkspaceExport(src, dest string) {
	z, err := zip.OpenReader(src)
	must(err)
	defer z.Close()
	var settings map[string][]byte
	must(decode(readEntry(&z.Reader, "settings.json", 64_000_000), &settings))
	originalCount := len(settings)
	for key := range deviceSettings {
		delete(settings, key)
	}
	var manifest Object
	must(decode(readEntry(&z.Reader, "manifest.json", manifestBudget(&z.Reader)), &manifest))
	renamed := map[string]string{}
	changed := map[string][]byte{}
	if number(manifest["version"]) == ledgerVersion {
		var index []ledgerPart
		must(decode(readEntry(&z.Reader, ledgerIndex, ledgerIndexBudget(&z.Reader)), &index))
		kept := []ledgerPart{}
		for i, p := range index {
			check(p.Size > 0 && (p.Size-1)/ledgerChunk+1 <= len(z.File), "Invalid ledger part")
			remove := p.Kind == "setting" && deviceSettings[p.Key]
			if remove || i != len(kept) {
				for j := 0; j < 1+(p.Size-1)/ledgerChunk; j++ {
					name := ledgerName(i, j)
					if remove {
						renamed[name] = ""
					} else {
						renamed[name] = ledgerName(len(kept), j)
					}
				}
			}
			if !remove {
				kept = append(kept, p)
			}
		}
		if len(kept) != len(index) {
			changed[ledgerIndex] = encode(kept)
		}
	}
	if len(settings) == originalCount && len(changed) == 0 {
		copyFile(src, dest)
		return
	}
	if len(settings) != originalCount {
		changed["settings.json"] = encode(settings)
	}
	if number(manifest["version"]) >= 12 {
		// نتحقق من البصمة الأصلية قبل تحديث بصمة الإعدادات حتى لا نخفي تلف ملف آخر.
		var members []*zip.File
		for _, f := range z.File {
			if f.Name != "employees.jsonl" && f.Name != "manifest.json" {
				members = append(members, f)
			}
		}
		sort.Slice(members, func(i, j int) bool { return members[i].Name < members[j].Name })
		before := sha256.New()
		next := map[string][]byte{}
		for _, f := range members {
			r, err := f.Open()
			must(err)
			digest := sha256.New()
			_, err = io.Copy(digest, r)
			r.Close()
			must(err)
			prefix := []byte(f.Name + "\x00")
			before.Write(prefix)
			original := digest.Sum(nil)
			before.Write(original)
			name := f.Name
			if target, ok := renamed[name]; ok {
				if target == "" {
					continue
				}
				name = target
			}
			if data, ok := changed[f.Name]; ok {
				digest := sha256.Sum256(data)
				next[name] = digest[:]
			} else {
				next[name] = original
			}
		}
		check(bytes.Equal(un64(str(manifest, "supportingDigest")), before.Sum(nil)), "فشل التحقق من سلامة أرشيف المزامنة.")
		manifest["supportingDigest"] = supportingHash(next)
		changed["manifest.json"] = encode(manifest)
	}
	out, err := os.OpenFile(dest, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	must(err)
	defer out.Close()
	writer := zip.NewWriter(out)
	for _, f := range z.File {
		if data, replace := changed[f.Name]; replace {
			header := f.FileHeader
			w, err := writer.CreateHeader(&header)
			must(err)
			_, err = w.Write(data)
			must(err)
		} else if name, ok := renamed[f.Name]; ok {
			if name != "" {
				renamedFile := *f
				renamedFile.Name = name
				must(writer.Copy(&renamedFile))
			}
		} else {
			must(writer.Copy(f))
		}
	}
	must(writer.Close())
	must(out.Sync())
}
