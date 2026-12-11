import 'whatwg-fetch';

const jsonHeaders = { Accept: 'application/json' };

// Public, anonymous endpoint backing the Template Hub "Find a Template" tab:
// every released version of one template, each with its properties_release.
export default class LabimotionTemplateBrowseFetcher {
  static fetchVersions(type, identifier) {
    const url = `/api/v1/labimotion_template_browse/${type}/versions?identifier=${encodeURIComponent(identifier)}`;
    return fetch(url, { credentials: 'same-origin', headers: jsonHeaders }).then((response) => {
      if (!response.ok) {
        return response.json().then((body) => {
          throw new Error((body && body.error) || `Request failed (${response.status})`);
        });
      }
      return response.json();
    });
  }
}