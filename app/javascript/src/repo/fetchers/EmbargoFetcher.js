import 'whatwg-fetch';

export default class EmbargoFetcher {
  static fetchEmbargoElements(id, page = 1, perPage = 10, state = 'All') {
    const stateParam = state && state !== 'All' ? `&state=${encodeURIComponent(state)}` : '';
    const api =
      `/api/v1/public/col_list.json?collection_id=${id}&page=${page}&per_page=${perPage}${stateParam}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }

  static fetchEmbargoElement(cid, el) {
    const api =
      `/api/v1/public/col_element.json?collection_id=${cid}&el_type=${el.type}&el_id=${el.id}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }

  static fetchEmbargo(id) {
    const api = `/api/v1/public/embargo.json?id=${id}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }

  static deleteEmbargo(id) {
    const api = '/api/v1/repository/embargo/delete';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ collection_id: id })
    }).then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static moveEmbargo(id, newEmbargo, element) {
    const api = '/api/v1/repository/embargo/move';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        collection_id: id, new_embargo: newEmbargo.value, element,
      })
    }).then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static refreshEmbargo(emb) {
    const api = '/api/v1/repository/embargo/refresh';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id: emb.id, collection_id: emb.element_id })
    }).then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static assignEmbargo(embargoVal, element) {
    const api = '/api/v1/repository/assign_embargo';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ new_embargo: embargoVal, element })
    }).then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static releaseEmbargo(id) {
    const api = '/api/v1/repository/embargo/release';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ collection_id: id })
    })
      .then(response => response.json())
      .then(json => {
        if (json.error) {
          console.log('json', json);
          alert(`Error releasing embargo: ${json.error} Please contact system administrator (chemotion-repository@lists.kit.edu).`);
        }
        return json;
      })
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  // Takes back a release that waits for the nightly run; answers { message } or { error }.
  static cancelEmbargoRelease(id) {
    const api = '/api/v1/repository/embargo/cancel_release';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ collection_id: id })
    })
      .then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  // One author list, the contributor's affiliations, or both, for every submission of a bundle.
  // Leave either out (undefined) to keep it as it is on each submission. The contributor id only
  // says whose affiliations these are: a submission deposited by someone else keeps its own. Only
  // ids travel: the server rebuilds the names, ORCIDs and affiliation labels from the user and
  // affiliation rows.
  static applyBundleAuthors(collectionId, { creators, contributor }) {
    const api = '/api/v1/repository/embargo/authors';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        collection_id: collectionId,
        creators,
        contributor,
      }),
    }).then(response => response.json())
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {
          error:
            'The author list or contributor affiliations could not be applied.',
        };
      });
  }

  // The references of a bundle are the union of its submissions' ones: each comes back with the
  // submissions citing it, next to the list of all submissions.
  static fetchBundleReferences(collectionId) {
    const api = `/api/v1/repository/embargo/references.json?collection_id=${collectionId}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => response.json())
      .catch((errorMessage) => {
        console.error(errorMessage);
        return { error: 'The references could not be loaded.' };
      });
  }

  // Puts one reference -- an existing one by `id`, or a new one -- on every submission of a bundle
  // under the citation type `ref.litype`. Answers with the updated list and what was written.
  static applyBundleReference(collectionId, ref) {
    const api = '/api/v1/repository/embargo/references';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ collection_id: collectionId, ref })
    }).then(response => response.json())
      .catch((errorMessage) => {
        console.error(errorMessage);
        return { error: 'The reference could not be applied.' };
      });
  }

  static removeBundleReference(collectionId, literatureId) {
    const params = new URLSearchParams({ collection_id: collectionId, literature_id: literatureId });
    return fetch(`/api/v1/repository/embargo/references?${params}`, {
      credentials: 'same-origin',
      method: 'DELETE',
      headers: { Accept: 'application/json' },
    }).then(response => response.json())
      .catch((errorMessage) => {
        console.error(errorMessage);
        return { error: 'The reference could not be removed.' };
      });
  }

  static generateEmbargoAccount(id) {
    const api = '/api/v1/repository/embargo/account';
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ collection_id: id })
    }).then(response => response.json())
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static repoFetchEmbargoElements(id) {
    const api = `/api/v1/repository/embargo/list.json?collection_id=${id}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }

  static repoFetchEmbargoElement(type, id) {
    const api = `/api/v1/repository/${type}.json?id=${id}&is_public=false`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }

  static fetchEmbargoCollections(isSubmit = false) {
    const api = `/api/v1/repository/embargo_list.json?is_submit=${isSubmit}`;
    return fetch(api, { credentials: 'same-origin'})
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json();
      })
      .catch((errorMessage) => {
        console.error(errorMessage);
        return {};
      });
  }
}
