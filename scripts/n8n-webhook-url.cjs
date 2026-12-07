// Compose sets the editor URL from its host port. Keep public webhook overrides
// intact, and reconcile old loopback settings with that same published port.
const configured = process.env.N8N_WEBHOOK_URL;
try {
  const editor = new URL(process.env.N8N_EDITOR_BASE_URL);
  const webhook = new URL(configured || editor.href);
  const host = webhook.hostname.toLowerCase().replace(/\.$/, "");
  const loopback = host === "localhost" || host === "[::1]" || /^127(?:\.\d{1,3}){3}$/.test(host);
  if (!["http:", "https:"].includes(webhook.protocol)) throw new Error();
  if (loopback) {
    // The URL path may be intentionally configured for a local reverse proxy.
    editor.pathname = webhook.pathname;
    editor.search = webhook.search;
    editor.hash = webhook.hash;
    process.stdout.write(editor.href);
  } else {
    process.stdout.write(configured);
  }
} catch {
  console.error("Invalid PolicyFlow editor or webhook URL. Use an absolute HTTP(S) URL.");
  process.exitCode = 1;
}
