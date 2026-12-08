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

func (g *drive) verifyUpload(ids []string) {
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
	next := make(map[string]blockReceipt, len(ids))
	for _, id := range ids {
		before := g.blockVersion(id)
		if before.Tag == "" || g.verified[id] != before {
			g.setTransferring(true)
			g.get(chunkPrefix, id, maxBlock)
			check(before == g.blockVersion(id), "تغيّر جزء من النسخة أثناء التحقق.")
		}
		next[id] = before
	}
	if g.receiptFile != "" {
		must(atomicFile(g.receiptFile, encode(next)))
	}
	g.verified = next
}
