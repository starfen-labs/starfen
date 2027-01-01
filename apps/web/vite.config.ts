import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

import { properNames } from "./scripts/proper-names.ts";

// In development the page asks this server, as if it came from there. It's a scratch one by default.
const server = process.env["STARFEN_SERVER"] ?? "http://127.0.0.1:7953";

// What is the server's own. It lets a device in only at its own address, so the development page
// asks as if it stood there, and signs for that address (`__SERVER__`).
const passed = ["/v1", "/shared", "/host", "/links", "/auth"];

const asServer = {
  target: server,
  changeOrigin: true,
  configure(proxy: { on(event: string, heard: (asking: { getHeader(name: string): unknown; setHeader(name: string, value: string): void }) => void): void }) {
    for (const event of ["proxyReq", "proxyReqWs"]) {
      proxy.on(event, (asking) => {
        if (asking.getHeader("origin") !== undefined) asking.setHeader("origin", server);
      });
    }
  },
};

// The oldest browsers that have all that the page is made of. The build writes what these need a prefix for.
const browsers = ["chrome123", "firefox128", "safari17.5", "ios17.5"];

export default defineConfig(({ command }) => ({
  // Where the page stands on the server that carries it. Another address is for one that shares its server.
  base: process.env["STARFEN_WEB_BASE"] ?? "/",
  define: { __SERVER__: JSON.stringify(command === "serve" ? server : "") },
  plugins: [properNames(), react()],
  build: { target: "es2023", cssTarget: browsers, cssMinify: true, reportCompressedSize: true },
  server: {
    host: "127.0.0.1",
    port: 7830,
    strictPort: true,
    // Only the page itself asks. Answering for other origins would also swallow every OPTIONS on its way to the server.
    cors: false,
    proxy: Object.fromEntries(passed.map((path) => [path, { ...asServer, ws: path === "/v1" }])),
  },
}));
