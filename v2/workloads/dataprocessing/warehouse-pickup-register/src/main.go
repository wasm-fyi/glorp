package main

import (
	"archive/zip"
	"bytes"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"io"
	"net/url"
	"slices"
	"strconv"
	"strings"
)

const manifest = `depot,product,quantity,state
PORT-A,cable,12,accepted
PORT-B,valve,9,accepted
PORT-A,cable,3,returned
PORT-A,gasket,6,accepted
PORT-B,valve,3,returned
PORT-C,cable,4,accepted
PORT-C,cable,2,returned
PORT-C,bearing,8,accepted
`

type pickup struct {
	Depot   string `json:"depot"`
	Product string `json:"product"`
	Units   int    `json:"units"`
	URL     string `json:"url"`
}

func receipt() []pickup {
	r := csv.NewReader(strings.NewReader(manifest))
	r.FieldsPerRecord = 4
	if _, err := r.Read(); err != nil {
		panic(err)
	}
	totals := map[[2]string]int{}
	for {
		record, err := r.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			panic(err)
		}
		units, err := strconv.Atoi(record[2])
		if err != nil {
			panic(err)
		}
		if record[3] == "returned" {
			units = -units
		}
		totals[[2]string{record[0], record[1]}] += units
	}
	rows := make([]pickup, 0, len(totals))
	for k, n := range totals {
		query := url.Values{
			"depot":   []string{k[0]},
			"product": []string{k[1]},
		}
		rows = append(rows, pickup{k[0], k[1], n, "/pickup?" + query.Encode()})
	}
	slices.SortFunc(rows, func(a, b pickup) int {
		if a.Depot != b.Depot {
			return strings.Compare(a.Depot, b.Depot)
		}
		return strings.Compare(a.Product, b.Product)
	})
	return rows
}

//go:wasmexport benchmark
func benchmark() uint32 {
	var buffer bytes.Buffer
	z := zip.NewWriter(&buffer)
	section, err := z.Create("receipts/by-depot.json")
	if err != nil {
		panic(err)
	}
	if err := json.NewEncoder(section).Encode(receipt()); err != nil {
		panic(err)
	}
	if err := z.Close(); err != nil {
		panic(err)
	}
	read, err := zip.NewReader(bytes.NewReader(buffer.Bytes()), int64(buffer.Len()))
	if err != nil {
		panic(err)
	}
	entry, err := read.Open("receipts/by-depot.json")
	if err != nil {
		panic(err)
	}
	defer entry.Close()
	var rows []pickup
	if err := json.NewDecoder(entry).Decode(&rows); err != nil {
		panic(err)
	}
	result := uint32(17)
	for _, row := range rows {
		line := fmt.Sprintf("%s/%s:%d:%s\n", row.Depot, row.Product, row.Units, row.URL)
		for _, b := range []byte(line) {
			result = result*31 + uint32(b)
		}
	}
	return result
}

func main() {}
