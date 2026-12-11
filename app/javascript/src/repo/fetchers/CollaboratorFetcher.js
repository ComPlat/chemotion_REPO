import 'whatwg-fetch';

export default class CollaboratorFetcher {

  static fetchMyCollaborations() {
    return fetch('/api/v1/collaborators/list', {
      credentials: 'same-origin'
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static AddMyCollaboration(params = {}) {
    return fetch('/api/v1/collaborators/add', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static createAddMyCollaboration(params = {}) {
    return fetch('/api/v1/collaborators/create', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }


  static addCollaboratorAff(params = {}) {
    return fetch('/api/v1/collaborators/add_aff', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static deleteCollaboration(params) {
    return fetch('/api/v1/collaborators/delete', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static deleteCollaboratorAff(params) {
    return fetch('/api/v1/collaborators/delete_aff', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static refreshOrcidAff(params) {
    return fetch('/api/v1/collaborators/refresh_orcid_aff', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static updateCollaborator(params) {
    return fetch('/api/v1/collaborators/update', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json());
  }

  // Resolves to the server's JSON, or to { error } when the request failed.
  static loadOrcidByUserId(params) {
    return fetch('/api/v1/collaborators/load_orcid', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .catch((errorMessage) => {
        console.log(errorMessage);
        return { error: 'The ORCID iDs could not be loaded. Please try again.' };
      });
  }

  // The ORCID iD and current affiliations from the profiles of the given users:
  // { affiliations: [{ id, orcid, affiliations: [{ id, label, ror_id }] }] }, or { error } when
  // the request failed.
  static loadProfileAffiliations(params) {
    return fetch('/api/v1/collaborators/load_affiliations', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .catch((errorMessage) => {
        console.log(errorMessage);
        return { error: 'Could not load the profile. Please try again.' };
      });
  }

  static fetchUsersByNameFirst(name, first, email) {
    return fetch(`/api/v1/collaborators/user.json?name=${name}&first=${first}&email=${email}`, {
      credentials: 'same-origin'
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static fetchandAddCollaboratorByOrcid(orcid) {
    return fetch(`/api/v1/collaborators/orcid.json?orcid=${orcid}`, {
      credentials: 'same-origin'
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }
}
