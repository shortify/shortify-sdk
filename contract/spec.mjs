import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

export const spec = JSON.parse(readFileSync(new URL("../openapi.json", import.meta.url), "utf8"))
export const operations = Object.entries(spec.paths).flatMap(([path, methods]) =>
    Object.entries(methods).map(([verb, operation]) => ({
        ...operation,
        method: verb.toUpperCase(),
        path,
        pattern: new RegExp("^" + path.replace(/\{\w+\}/g, "[^/]+") + "$"),
        scope: Object.keys(operation.security[0])[0],
        status: Number(Object.keys(operation.responses).find(status => status.startsWith("2"))),
    }))
)

export function checkContract() {
    assert.equal(operations.length, 25)
    const ids = new Set()
    for (const { path, scope, operationId, status, parameters } of operations) {
        assert.ok(operationId && !ids.has(operationId), "Missing or duplicate operationId for " + path)
        ids.add(operationId)
        const headers = parameters.filter(param => param.in === "header").map(param => param.name)
        for (const name of ["x-request-id", "x-shortify-sdk-name", "x-shortify-sdk-version"]) {
            assert.ok(headers.includes(name), "Missing " + name + " in " + operationId)
        }
        assert.ok(status, path)
    }
    for (const [, ref] of JSON.stringify(spec).matchAll(/"\$ref":"#\/([^"]+)"/g)) {
        assert.ok(ref.split("/").reduce((parent, name) => parent?.[name], spec), "Broken reference " + ref)
    }
    console.log("Verified " + operations.length + " SDK operations against openapi.json")
}

if (import.meta.main) checkContract()
