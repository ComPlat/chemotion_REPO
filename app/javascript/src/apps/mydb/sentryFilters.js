// Errors Sentry drops before sending: they come from code that is not ours.

// Thrown by scripts that browser extensions and in-app browsers inject to
// read our JSON-LD: they assume a string @context, ours is an object.
// Zotero Connector loses its background page in Safari.
export const ignoreErrors = [/@context(?:["']\])?\.toLowerCase/, /Zotero Connector:/];

// Errors raised in extension scripts are the extension's, not ours.
export const denyUrls = [/^webkit-masked-url:\/\//, /^(chrome|moz|safari|safari-web)-extension:\/\//];
