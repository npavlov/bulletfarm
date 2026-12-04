// Package apigen holds the server types and interfaces generated from
// api/openapi.yaml. Do not edit api.gen.go by hand; run `make generate`.
package apigen

//go:generate go run github.com/oapi-codegen/oapi-codegen/v2/cmd/oapi-codegen@v2.6.0 -config oapi-codegen.yaml ../../api/openapi.yaml
