package main

import "encoding/json"

func jsonMarshalIndent(v any) ([]byte, error) { return json.MarshalIndent(v, "", "  ") }
func jsonUnmarshal(raw []byte, v any) error   { return json.Unmarshal(raw, v) }
