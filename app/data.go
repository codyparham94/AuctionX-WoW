package main

// Collects what the page needs: the AuctionX SavedVariables, the addon's recipe
// and source tables, TSM's AppData.lua and BootyBay Broker's last full scan.
// Everything is read-only.

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Common WoW Forever install locations; -wow overrides.
var wowDirs = []string{
	`C:\Program Files (x86)\World of Warcraft\_forever_`,
	`D:\Games\World of Warcraft\_forever_`,
}

type sources struct {
	wow, ax, bbb, tsm, recipes, srcs string
}

// findSources picks the WoW install whose AuctionX.lua was written last.
func findSources(override string) (sources, error) {
	dirs := wowDirs
	if override != "" {
		dirs = []string{override}
	}
	var best sources
	var bestT time.Time
	for _, w := range dirs {
		matches, _ := filepath.Glob(filepath.Join(w, "WTF", "Account", "*", "SavedVariables", "AuctionX.lua"))
		for _, m := range matches {
			st, err := os.Stat(m)
			if err != nil || !st.ModTime().After(bestT) {
				continue
			}
			sv := filepath.Dir(m)
			add := filepath.Join(w, "Interface", "AddOns")
			best, bestT = sources{
				wow: w, ax: m, bbb: filepath.Join(sv, "BootyBayBroker.lua"),
				tsm:     filepath.Join(add, "TradeSkillMaster_AppHelper", "AppData.lua"),
				recipes: filepath.Join(add, "AuctionX", "Recipes.lua"),
				srcs:    filepath.Join(add, "AuctionX", "Sources.lua"),
			}, st.ModTime()
		}
	}
	if best.ax == "" {
		return best, fmt.Errorf("no AuctionX.lua under %s: log in with the addon enabled, then /reload", strings.Join(dirs, " or "))
	}
	return best, nil
}

// stamp changes whenever any input file is rewritten.
func (s sources) stamp() string {
	var b strings.Builder
	for _, p := range []string{s.ax, s.bbb, s.tsm, s.recipes, s.srcs} {
		if st, err := os.Stat(p); err == nil {
			fmt.Fprintf(&b, "%d;", st.ModTime().UnixNano())
		}
	}
	return b.String()
}

func readLua(path string) (map[string]any, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return parseLua(string(b))
}

func load(s sources) (map[string]any, error) {
	out := map[string]any{"now": time.Now().Unix(), "wow": s.wow, "sv": s.ax}
	sv, err := readLua(s.ax)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", s.ax, err)
	}
	if st, err := os.Stat(s.ax); err == nil {
		out["svAt"] = st.ModTime().Unix()
	}
	ax, _ := sv["AuctionXDB"].(map[string]any)
	if ax == nil {
		return nil, fmt.Errorf("%s has no AuctionXDB", s.ax)
	}
	if l, ok := ax["ledger"].(map[string]any); ok {
		delete(l, "seen") // dedupe keys, not needed here
	}
	out["ax"] = ax
	// recipe and source tables shipped with the addon (missing = those tabs stay empty)
	if r, err := readLua(s.recipes); err == nil {
		out["recipes"], out["cooldown"] = r["AX.RECIPES"], r["AX.COOLDOWN"]
	}
	if r, err := readLua(s.srcs); err == nil {
		out["sources"], out["vendors"] = r["AX.SOURCES"], r["AX.VENDORS"]
	}
	if t, err := loadTSM(s.tsm); err == nil {
		out["tsm"] = t
	}
	if b, err := loadBBB(s.bbb); err == nil && b != nil {
		out["bbb"] = b
	}
	return out, nil
}

// ---------------------------------------------------------------------------
// TSM: AppData.lua, kept in sync by the TSM desktop app.
// ---------------------------------------------------------------------------
var (
	tsmBlock = regexp.MustCompile(`(?s)LoadData\("(\w+)","([^"]*)",\[\[return \{downloadTime=(\d+),fields=\{([^}]*)\},data=\{(.*?)\}\}\]\]\)`)
	tsmRow   = regexp.MustCompile(`\{([^{}]*)\}`)
	tsmField = map[string]string{"marketValue": "market", "minBuyout": "min_buyout", "numAuctions": "num_auctions",
		"marketValueRecent": "recent", "historical": "historical", "regionMarketValue": "region_market",
		"regionSale": "region_sale", "regionSoldPerDay": "region_sold_per_day",
		"regionSalePercent": "region_sale_rate", "regionHistorical": "region_historical"}
)

// tsmNum decodes TSM's base-32 numbers (values over 6 digits carry 30 high bits).
func tsmNum(v string) float64 {
	v = strings.TrimSpace(v)
	if len(v) > 6 {
		lo, _ := strconv.ParseInt(v[len(v)-6:], 32, 64)
		hi, _ := strconv.ParseInt(v[:len(v)-6], 32, 64)
		return float64(lo + hi<<30)
	}
	n, _ := strconv.ParseInt(v, 32, 64)
	return float64(n)
}

func loadTSM(path string) (map[string]any, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	items := map[string]map[string]float64{}
	var realmAt, regionAt int64
	realm := ""
	for _, m := range tsmBlock.FindAllStringSubmatch(string(b), -1) {
		t, _ := strconv.ParseInt(m[3], 10, 64)
		if m[1] == "AUCTIONDB_NON_COMMODITY_DATA" {
			realmAt, realm = t, m[2]
		} else if strings.HasPrefix(m[1], "AUCTIONDB_REGION") && t > regionAt {
			regionAt = t
		}
		fields := strings.Split(m[4], ",")
		for _, row := range tsmRow.FindAllStringSubmatch(m[5], -1) {
			parts := strings.Split(row[1], ",")
			if _, err := strconv.Atoi(parts[0]); err != nil {
				continue // item variants ("i:123::i1")
			}
			it := items[parts[0]]
			if it == nil {
				it = map[string]float64{}
				items[parts[0]] = it
			}
			for i := 1; i < len(parts) && i < len(fields); i++ {
				f := tsmField[strings.Trim(fields[i], `"`)]
				if f == "" {
					continue
				}
				n := tsmNum(parts[i])
				if f == "region_sold_per_day" || f == "region_sale_rate" {
					n /= 1000
				}
				it[f] = n
			}
		}
	}
	return map[string]any{"items": items, "realmAt": realmAt, "regionAt": regionAt, "realm": realm}, nil
}

// ---------------------------------------------------------------------------
// BootyBay Broker: its newest complete export (a full replicate scan) as
// ladders in AuctionX's "unit:qty,..." format.
// ---------------------------------------------------------------------------
func loadBBB(path string) (map[string]any, error) {
	sv, err := readLua(path)
	if err != nil {
		return nil, err
	}
	db, _ := sv["BootyBayBrokerDB"].(map[string]any)
	g, _ := db["global"].(map[string]any)
	exports, _ := g["exports"].(map[string]any)
	var best map[string]any
	var bestAt int64
	var realm string
	for k, v := range exports {
		e, _ := v.(map[string]any)
		at, _ := e["scannedAt"].(int64)
		if e != nil && at > bestAt {
			best, bestAt, realm = e, at, k
		}
	}
	if best == nil {
		return nil, nil
	}
	tiers := map[string]map[int64]int64{}
	chunks, _ := best["auctionsPacked"].([]any)
	for _, c := range chunks {
		s, _ := c.(string)
		for _, rec := range strings.Split(s, ";") {
			f := strings.Split(rec, ",")
			if len(f) < 3 {
				continue
			}
			q, _ := strconv.ParseInt(f[1], 10, 64)
			u, _ := strconv.ParseInt(f[2], 10, 64)
			if u <= 0 || q <= 0 {
				continue // bid-only listings
			}
			t := tiers[f[0]]
			if t == nil {
				t = map[int64]int64{}
				tiers[f[0]] = t
			}
			t[u] += q
		}
	}
	ladders := make(map[string]string, len(tiers))
	for id, t := range tiers {
		prices := make([]int64, 0, len(t))
		for p := range t {
			prices = append(prices, p)
		}
		sort.Slice(prices, func(i, j int) bool { return prices[i] < prices[j] })
		parts := make([]string, len(prices))
		for i, p := range prices {
			parts[i] = fmt.Sprintf("%d:%d", p, t[p])
		}
		ladders[id] = strings.Join(parts, ",")
	}
	return map[string]any{"at": bestAt, "realm": realm, "ladders": ladders}, nil
}
