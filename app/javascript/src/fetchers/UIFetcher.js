import 'whatwg-fetch';
import { camelizeKeys } from 'humps';

import Sample from 'src/models/Sample';
import Reaction from 'src/models/Reaction';

// Memoised response of fetchNMRDisplayerHost; see the comment there.
let nmrDisplayerHost = null;

export default class UIFetcher {
  static initialize() {
    const promise = fetch('/api/v1/ui/initialize', {
      credentials: 'same-origin',
    }).then(response => response.json())
      .then(json => camelizeKeys(json))
      .catch(err => console.log(err)); // eslint-disable-line

    return promise;
  }

  static fetchByUIState(params, method = 'POST') {
    return fetch('/api/v1/ui_state/', {
      credentials: 'same-origin',
      method,
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(params)
    }).then(response => response.json())
      .then((json) => {
        if (method === 'DELETE') { return json; }
        const samples = json.samples.map(s => new Sample(s));
        const reactions = json.reactions.map(r => new Reaction(r));
        return { samples, reactions };
      })
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static loadReport(params, loadType) {
    const tParams = Object.assign({}, params, { loadType });

    return fetch('/api/v1/ui_state/load_report', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(tParams),
    }).then(response => response.json())
      .then((json) => {
        const samples = json.samples.map(s => new Sample(s));
        const reactions = json.reactions.map(r => new Reaction(r));
        return { samples, reactions };
      })
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  // The wrapper URL is static server config (Rails.configuration.spectra), but
  // every NMRiumDisplayer asks for it in componentDidMount and a detail page
  // mounts several — the reaction itself plus one per product. Share the
  // in-flight promise so they all cost a single request.
  //
  // An answer that carries no URL is deliberately not remembered: a transient
  // failure would otherwise disable NMRium until the page is reloaded, so the
  // next mount retries exactly as it did before this memo existed.
  static fetchNMRDisplayerHost() {
    if (nmrDisplayerHost) return nmrDisplayerHost;

    const forget = (result) => {
      nmrDisplayerHost = null;
      return result;
    };

    nmrDisplayerHost = fetch('/api/v1/chemspectra/nmrium_wrapper/host_name', {
      credentials: 'same-origin',
      method: 'GET',
    }).then((response) => {
      return response.json();
    }).then((json) => {
      return json?.nmrium_url ? json : forget(json);
    }).catch((errorMessage) => {
      console.log(errorMessage);
      // Callers destructure the result, so keep the shape when the request
      // fails or the body is not JSON (a login redirect or a gateway error
      // page); returning undefined here throws in the caller instead.
      return forget({});
    });

    return nmrDisplayerHost;
  }
}
