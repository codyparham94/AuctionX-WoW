package main

import (
	"encoding/json"
	"testing"
)

func TestParseLua(t *testing.T) {
	src := `local _, AX = ...
-- comment
AX.V = { [66] = { "Tharynn \"B\"", 1429, 74.4, 1, nil }, [7] = { 25, "trainer", nil, nil } }
DB = {
["items"] = { [2589] = { ["n"] = "Linen\195\169", ["q"] = 1 } },
["list"] = { { ["k"] = "sold", }, -- [1]
{ ["k"] = "bought" } },
["empty"] = {},
neg = -1.5e2, hex = 0x10, ok = true,
}`
	v, err := parseLua(src)
	if err != nil {
		t.Fatal(err)
	}
	got, _ := json.Marshal(v)
	want := `{"AX.V":{"66":["Tharynn \"B\"",1429,74.4,1,null],"7":[25,"trainer",null,null]},"DB":{"empty":{},"hex":16,"items":{"2589":{"n":"Linené","q":1}},"list":[{"k":"sold"},{"k":"bought"}],"neg":-150,"ok":true}}`
	if string(got) != want {
		t.Fatalf("\ngot  %s\nwant %s", got, want)
	}
	if n := tsmNum("7E3"); n != 7*1024+14*32+3 {
		t.Fatalf("tsmNum = %v", n)
	}
}
