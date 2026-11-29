// Fixed process arguments in the published manifest are the exact code Alas approves.
import { readFileSync, writeFileSync } from "node:fs";
const local = path => new URL(path, import.meta.url);
const manifest = JSON.parse(readFileSync(local("plugin.json"), "utf8"));
const common = readFileSync(local("readers/cli.rb"), "utf8");
for (const process of manifest.processes) {
  process.command = ["/usr/bin/ruby", "--disable-gems", "-e", common + readFileSync(local("readers/" + process.id + ".rb"), "utf8")];
}
writeFileSync(local("plugin.json"), JSON.stringify(manifest, null, 2) + "\n");
