import 'whatwg-fetch';

const jsonHeaders = {
  Accept: 'application/json',
  'Content-Type': 'application/json',
};

const handle = (response) => {
  if (response.status === 204) return null;
  return response.json().then((body) => {
    if (!response.ok) {
      const message = (body && body.error) || `Request failed (${response.status})`;
      throw new Error(message);
    }
    return body;
  });
};

const base = (type, id) => `/api/v1/labimotion_doi/${type}/${id}`;

export default class LabimotionDoiFetcher {
  static fetchState(type, id) {
    return fetch(base(type, id), { credentials: 'same-origin', headers: jsonHeaders }).then(handle);
  }

  static fetchMetadataXml(type, id) {
    return fetch(`${base(type, id)}/metadata_xml`, { credentials: 'same-origin', headers: jsonHeaders })
      .then(handle)
      .then((body) => (body && body.versions) || []);
  }

  // DOI state (reserved / released) per template of a type, keyed by klass id.
  // Drives the colour-coded DOI icon in the designer grid.
  static fetchStates(type) {
    return fetch(`/api/v1/labimotion_doi/${type}/states`, { credentials: 'same-origin', headers: jsonHeaders })
      .then(handle)
      .then((body) => (body && body.states) || {});
  }

  // Public, anonymous endpoint: released DOIs + publication metadata for every
  // released template of a type. Used by the LabIMotion Template Hub.
  static fetchReleasedDois(type) {
    return fetch(`/api/v1/labimotion_doi/public/${type}/released`, {
      credentials: 'same-origin',
      headers: jsonHeaders,
    })
      .then(handle)
      .then((body) => (body && body.released_dois) || []);
  }

  static updatePublication(type, id, publication) {
    return fetch(`${base(type, id)}/publication_metadata`, {
      credentials: 'same-origin',
      method: 'PUT',
      headers: jsonHeaders,
      body: JSON.stringify({ publication }),
    }).then(handle);
  }

  static reserveDoi(type, id) {
    return fetch(`${base(type, id)}/reserve_doi`, {
      credentials: 'same-origin',
      method: 'POST',
      headers: jsonHeaders,
    }).then(handle);
  }

  static releaseDoi(type, id) {
    return fetch(`${base(type, id)}/release_doi`, {
      credentials: 'same-origin',
      method: 'POST',
      headers: jsonHeaders,
    }).then(handle);
  }
}
