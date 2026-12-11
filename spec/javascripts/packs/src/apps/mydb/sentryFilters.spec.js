import expect from 'expect';
import { describe, it } from 'mocha';

import { ignoreErrors, denyUrls } from 'src/apps/mydb/sentryFilters';

const ignored = (message) => ignoreErrors.some((pattern) => pattern.test(message));
const denied = (url) => denyUrls.some((pattern) => pattern.test(url));

describe('sentryFilters', () => {
  describe('ignoreErrors', () => {
    // How each engine words `e["@context"].toLowerCase()` on an object @context.
    it('ignores the injected JSON-LD crash in every engine', () => {
      [
        // JavaScriptCore (Safari) copies the call site.
        'e["@context"].toLowerCase is not a function. (In \'e["@context"].toLowerCase()\')',
        // V8 (Chrome, Edge, Android WebView) prints the key in dot form.
        'e.@context.toLowerCase is not a function',
        // SpiderMonkey (Firefox) quotes it with single quotes.
        "e['@context'].toLowerCase is not a function",
      ].forEach((message) => expect(ignored(message)).toBe(true));
    });

    it('ignores the Zotero Connector error however it is wrapped', () => {
      expect(ignored('Zotero Connector: background page unavailable')).toBe(true);
      expect(ignored('Non-Error promise rejection captured with value: Zotero Connector: x')).toBe(true);
    });

    it('keeps errors from our own code', () => {
      expect(ignored('e.name.toLowerCase is not a function')).toBe(false);
      expect(ignored("Cannot read properties of undefined (reading 'toLowerCase')")).toBe(false);
    });
  });

  describe('denyUrls', () => {
    it('drops errors raised in extension scripts', () => {
      [
        'webkit-masked-url://hidden/',
        'chrome-extension://abc/content.js',
        'moz-extension://abc/content.js',
        'safari-web-extension://abc/content.js',
        'safari-extension://abc/content.js',
      ].forEach((url) => expect(denied(url)).toBe(true));
    });

    it('keeps errors from our own bundles', () => {
      expect(denied('https://www.chemotion-repository.net/packs/js/application.js')).toBe(false);
    });
  });
});
