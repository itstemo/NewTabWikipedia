// Wikimedia thumbnail paths keep the full filename one level above the
// derivative. Do not guess from its last segment (often truncated or a PNG).
function commonsFilePage(source) {
  if (!source) return null;
  try {
    const url = new URL(source);
    const cdn = url.origin === "https://thumb.wikimedia.org";
    if (!cdn && url.origin !== "https://upload.wikimedia.org") return null;
    const match = url.pathname.match(/^\/wikipedia\/commons\/(thumb\/)?[a-f0-9]\/[a-f0-9]{2}\/([^/]+)(\/[^/]+)?$/);
    if (!match || Boolean(match[1]) !== Boolean(match[3])) return null;
    if (cdn && !match[1]) return null;
    const name = decodeURIComponent(match[2]);
    if (name.includes("/")) return null;
    return "https://commons.wikimedia.org/wiki/File:" + encodeURIComponent(name);
  } catch {
    return null;
  }
}
if (typeof module !== "undefined") module.exports = commonsFilePage;
