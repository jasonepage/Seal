// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  swap-dev.mjs
//
//  The Swap on this Mac: the site and the real relay code, with CloudKit in
//  memory. Nothing leaves the machine and nothing is kept.
//
//      node tools/swap-dev.mjs            then open http://localhost:8787/swap/
//
//  A debug build of the app talks to it with SEAL_SWAP_RELAY=http://localhost:8787
//  in its environment.

import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";
import { relaySwap } from "../worker/index.js";
import { MemoryCloudKit } from "./webtests/swap-memory.mjs";

const site = fileURLToPath(new URL("../site/", import.meta.url));
const port = 8787, origin = `http://localhost:${port}`;
const server = new MemoryCloudKit();
const policy = /\/swap\/\*\n  Content-Security-Policy: (.*)/.exec(await readFile(join(site, "_headers"), "utf8"))[1];
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".webp": "image/webp", ".png": "image/png", ".svg": "image/svg+xml", ".woff2": "font/woff2" };

createServer(async (req, res) => {
  const { pathname } = new URL(req.url, origin);
  if (pathname.startsWith("/relay/swap/")) {
    const body = Buffer.concat(await req.toArray());
    const out = await relaySwap(new Request(origin + pathname, { method: "POST", headers: { Origin: req.headers.origin ?? "" }, body }),
      { ALLOWED_ORIGIN: origin, CLOUDKIT_PRIVATE_KEY: "dev" }, { server });
    res.writeHead(out.status, { "Content-Type": "application/json" }).end(await out.text());
    return;
  }
  const path = normalize(join(site, pathname.endsWith("/") ? pathname + "index.html" : pathname));
  try {
    if (!path.startsWith(site)) throw new Error("outside the site");
    const file = await readFile(path);
    res.writeHead(200, { "Content-Type": types[extname(path)] ?? "application/octet-stream", "Content-Security-Policy": policy }).end(file);
  } catch { res.writeHead(404).end("not found"); }
}).listen(port, "127.0.0.1", () => console.log(`The Swap is at ${origin}/swap/`));
