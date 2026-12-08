package workspace

import "os"

// Opaque versions identify an already verified observation, never a first-time proof of integrity.
type blockReceipt struct{ Folder, Item, Tag string }

func (g *drive) blockVersion(id string) blockReceipt {
	code, body := g.request("GET", g.root+chunkPrefix+id+"?$select=id,eTag,name", nil, nil, 1<<20)
	ok(code)
	var m item
	must(decode(body, &m))
	check(m.ID != "" && m.Name == chunkPrefix+id, "Unexpected OneDrive block identity")
	return blockReceipt{g.folder, m.ID, m.ETag}
}

func (g *drive) loadReceipts() {
	if g.verified == nil {
		g.verified = map[string]blockReceipt{}
		if g.receiptFile != "" {
			if b, e := os.ReadFile(g.receiptFile); e == nil {
				var saved map[string]blockReceipt
				if decode(b, &saved) == nil && saved != nil {
					g.verified = saved
				}
			}
		}
	}
}

func (g *drive) saveReceipts(next map[string]blockReceipt) {
	if g.receiptFile != "" {
		must(atomicFile(g.receiptFile, encode(next)))
	}
	g.verified = next
}

func (g *drive) verifyUpload(local *os.File, ids []string, refs map[string]blockRef) {
	g.loadReceipts()
	next := make(map[string]blockReceipt, len(ids))
	for _, id := range ids {
		before := g.blockVersion(id)
		if before.Tag == "" || g.verified[id] != before {
			g.setTransferring(true)
			r := refs[id]
			_, matches := g.blobMatches(g.root+chunkPrefix+id, id, r.size)
			if !matches {
				// Repair from the exact local block. ensureBlob verifies its hash and
				// uses the server item's ETag for replacement, then verifies the result.
				data := make([]byte, r.size)
				_, err := local.ReadAt(data, r.offset)
				must(err)
				g.ensureBlob(chunkPrefix, id, data, true)
				before = g.blockVersion(id)
				g.get(chunkPrefix, id, maxBlock)
			}
			check(before == g.blockVersion(id), "تغيّر جزء من النسخة أثناء التحقق.")
		}
		next[id] = before
	}
	g.saveReceipts(next)
}
