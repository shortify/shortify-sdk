import assert from "node:assert/strict"
import { existsSync, readFileSync, statSync } from "node:fs"
import { join, resolve, dirname } from "node:path"
import { fileURLToPath } from "node:url"
import { operations } from "./spec.mjs"

const root = fileURLToPath(new URL("../", import.meta.url))
const read = file => readFileSync(join(root, file), "utf8")
const api = read("docs/api.md")
const index = read("README.md")

for (const operation of operations) {
  assert.ok(api.includes("| " + operation.method + " | `" + operation.path.slice(3) + "` |"),
    "Missing operation in docs/api.md: " + operation.operationId)
}
for (const sdk of ["javascript", "kotlin", "java", "swift", "dart", "go", "python", "php", "ruby", "dotnet", "rust"]) {
  assert.ok(index.includes("(" + sdk + "/README.md"), "Missing SDK guide: " + sdk)
}

const seen = new Set()
function verify(file) {
  if (seen.has(file)) return
  seen.add(file)
  const body = readFileSync(file, "utf8")
  assert.equal((body.match(/^```/gm) || []).length % 2, 0, "Unclosed code fence in " + file)
  for (const [, href] of body.matchAll(/\]\(([^)\s]+)\)/g)) {
    if (href.startsWith("https://")) continue
    const [path, anchor] = href.split("#")
    const target = path ? resolve(dirname(file), path) : file
    assert.ok(existsSync(target), "Broken link in " + file + ": " + href)
    if (!statSync(target).isFile() || !target.endsWith(".md")) continue
    if (anchor) {
      const headings = Array.from(readFileSync(target, "utf8").matchAll(/^#+ (.+)$/gm),
        ([, label]) => label.toLowerCase().replace(/[^a-z0-9 -]/g, "").replaceAll(" ", "-"))
      assert.ok(headings.includes(anchor), "Unknown heading: " + href)
    }
    verify(target)
  }
}
verify(join(root, "README.md"))
console.log("Verified " + seen.size + " SDK guides, local links and the operations table")
