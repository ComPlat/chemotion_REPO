import 'whatwg-fetch';
import Sample from 'src/models/Sample';
import Reaction from 'src/models/Reaction';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';

const AnalysisIdstoPublish = element => (
  element
    .analysisArray()
    .filter(
      a =>
        a.extended_metadata.publish &&
        (a.extended_metadata.publish === true ||
          a.extended_metadata.publish === 'true')
    )
    .map(container => {
      return container.link_id ? container.link_id : container.id;
    })
);

export default class RepositoryFetcher {
  static reviewPublish(element) {
    const { id, type } = element;
    return fetch('/api/v1/repository/reviewing/submit', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ id, type }),
    })
      .then(response => response.json())
      .then(json => {
        if (json.error) {
          const notification = {
            title: 'Failed to Submit for Review',
            message: `Error: ${json.error}`,
            level: 'error',
            dismissible: 'button',
            autoDismiss: 6,
            position: 'tr',
            uid: 'publish_error',
          };
          NotificationActions.add(notification);
          return null;
        }
        if (typeof json.reaction !== 'undefined') {
          json.reaction.can_publish = false;
          json.reaction.can_update = false;
          return new Reaction(json.reaction);
        }
        if (type === 'sample') {
          json.sample.can_publish = false;
          json.sample.can_update = false;
          return new Sample(json.sample);
        }
        return null;
      })
      .catch(errorMessage => {
        console.log(errorMessage);
      });
  }

  static publishSample(params, option = null) {
    const {
      sample, coauthors, reviewers, refs, embargo, license, addMe, addGroupLead,
    } = params;
    const analysesIds = AnalysisIdstoPublish(sample);
    return fetch(`/api/v1/repository/publishSample/${option ? 'dois' : ''}`, {
      credentials: 'same-origin',
      method: option ? 'PUT' : 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        id: sample.id,
        analysesIds,
        coauthors,
        reviewers,
        refs,
        embargo,
        license,
        init_comment: sample.versionComment,
        addMe,
        addGroupLead,
      }),
    })
      .then(response => {
        return response.json();
      })
      .then(json => {
        if (json.error) {
          const notification = {
            title: 'Failed to Publish Sample',
            message: `Error: ${json.error}`,
            level: 'error',
            dismissible: 'button',
            autoDismiss: 6,
            position: 'tr',
            uid: 'publish_sample_error',
          };
          NotificationActions.add(notification);
          return null;
        }
        return { element: sample, closeView: true };
      })
      .catch(errorMessage => {
        console.log(errorMessage);
      });
  }

  // The ids of the samples and reactions checked in the element list,
  // "select all" included.
  static fetchBulkSelection(uiState) {
    const toArray = (ids) => (ids?.toArray ? ids.toArray() : ids);
    const toSelection = (s) => s && {
      checkedAll: s.checkedAll,
      checkedIds: toArray(s.checkedIds),
      uncheckedIds: toArray(s.uncheckedIds),
    };
    return fetch('/api/v1/repository/publishBulk/selection', {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        ui_state: {
          collection_id: uiState.currentCollection.id,
          is_sync_to_me: !!uiState.isSync,
          sample: toSelection(uiState.sample),
          reaction: toSelection(uiState.reaction),
        },
      }),
    }).then((response) => response.json());
  }

  // Resolves to the submitted elements, or null when the request was refused.
  static publishBulk(params) {
    return fetch('/api/v1/repository/publishBulk', {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify(params),
    })
      .then((response) => response.json())
      .then((json) => {
        if (!json.error) return json.elements;
        NotificationActions.add({
          title: 'Failed to Submit',
          message: `Error: ${json.error}`,
          level: 'error',
          dismissible: 'button',
          autoDismiss: 6,
          position: 'tr',
          uid: 'publish_bulk_error',
        });
        return null;
      })
      .catch((errorMessage) => {
        console.log(errorMessage);
        return null;
      });
  }

  static publishReactionScheme(params) {
    const {
      reaction,
      coauthors,
      reviewers,
      embargo,
      license,
      addMe,
      addGroupLead,
      schemeDesc,
    } = params;
    const analysesIds = reaction.samples.reduce(
      (acc, s) => acc.concat(AnalysisIdstoPublish(s)),
      AnalysisIdstoPublish(reaction)
    );
    return fetch('/api/v1/repository/publishReactionScheme', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        id: reaction.id,
        temperature: reaction.temperature,
        duration: reaction.durationDisplay,
        products: reaction.products,
        analysesIds,
        schemeDesc,
        coauthors,
        reviewers,
        embargo,
        license,
        init_comment: reaction.versionComment,
        addMe,
        addGroupLead,
      }),
    })
      .then(response => {
        if (response.headers.get('content-type')?.includes('application/json')) {
          return response.json();
        } else {
          throw new Error(response.statusText);
        }
      })
      .then(json => {
        if (json.error) {
          const notification = {
            title: 'Failed to Publish Reaction Scheme',
            message: `Error: ${json.error}`,
            level: 'error',
            dismissible: 'button',
            autoDismiss: 6,
            position: 'tr',
            uid: 'publish_reaction_error',
          };
          NotificationActions.add(notification);
          return null;
        }
        return reaction;
      })
      .catch(errorMessage => {
        console.log('errorMessage', errorMessage);
        const notification = {
          title: 'Failed to Publish Scheme Only Reaction',
          message: `Error: ${errorMessage}`,
          level: 'error',
          dismissible: 'button',
          autoDismiss: 6,
          position: 'tr',
          uid: 'publish_reaction_error',
        };
        NotificationActions.add(notification);
        return null;
      });
  }

  static publishReaction(params, option = null) {
    const {
      reaction,
      coauthors,
      reviewers,
      refs,
      embargo,
      license,
      isFullyPublish,
      addMe,
      addGroupLead,
    } = params;
    if (!isFullyPublish) return this.publishReactionScheme(params);
    const analysesIds = reaction.samples.reduce(
      (acc, s) => acc.concat(AnalysisIdstoPublish(s)),
      AnalysisIdstoPublish(reaction)
    );
    return fetch(`/api/v1/repository/publishReaction/${option ? 'dois' : ''}`, {
      credentials: 'same-origin',
      method: option ? 'PUT' : 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        id: reaction.id,
        analysesIds,
        coauthors,
        reviewers,
        refs,
        embargo,
        license,
        init_comment: reaction.versionComment,
        addMe,
        addGroupLead,
      })
    })
      .then(response => {
        if (response.headers.get('content-type')?.includes('application/json')) {
          return response.json();
        } else {
          throw new Error(response.statusText);
        }
      })
      .then(json => {
        if (json.error) {
          const notification = {
            title: 'Failed to Publish Reaction',
            message: `Error: ${json.error}`,
            level: 'error',
            dismissible: 'button',
            autoDismiss: 6,
            position: 'tr',
            uid: 'publish_reaction_error',
          };
          NotificationActions.add(notification);
          return null;
        }
        if (option === 'dois') {
          json.reaction.can_publish = true;
          json.reaction.can_update = true;
        }
        return reaction;
      })
      .catch(errorMessage => {
        console.log('errorMessage', errorMessage);
        const notification = {
          title: 'Failed to Publish Reaction',
          message: `Error: ${errorMessage}`,
          level: 'error',
          dismissible: 'button',
          autoDismiss: 6,
          position: 'tr',
          uid: 'publish_reaction_error',
        };
        NotificationActions.add(notification);
        return null;
      });
  }

  static fetchReviewElements(
    type,
    state,
    label,
    searchType,
    searchValue,
    page,
    perPage
  ) {
    const strApi = '/api/v1/repository/review_list.json?';
    const paramSearchType =
      searchType && searchType !== '' ? `&search_type=${searchType}` : '';
    const paramSearchValue =
      searchValue && searchValue !== '' ? `&search_value=${searchValue}` : '';
    const searchLabel = label === null ? '' : `&label=${label}`;
    const paramPage = `&page=${page}&per_page=${perPage}`;
    const api = `${strApi}type=${type}&state=${state}${searchLabel}${paramSearchType}${paramSearchValue}${paramPage}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => {
        if (!response.ok) throw new Error(response.statusText);
        return response.json().then(json => {
          if (!json?.elements) throw new Error('Invalid response');
          return {
            elements: json.elements,
            page: parseInt(response.headers.get('X-Page'), 10),
            pages: parseInt(response.headers.get('X-Total-Pages'), 10),
            perPage: parseInt(response.headers.get('X-Per-Page'), 10),
            // Row count across all pages, for the list header. Set by
            // grape-kaminari alongside the other X-* headers.
            totalElements: parseInt(response.headers.get('X-Total'), 10) || 0,
            selectType: type,
            selectState: state,
            searchType,
            searchValue,
          };
        });
      })
      .catch(errorMessage => {
        console.error(errorMessage);
        return {
          elements: [],
          page: 1,
          pages: 1,
          perPage,
          totalElements: 0,
          selectType: type,
          selectState: state,
          searchType,
          searchValue,
        };
      });
  }

  static fetchReaction(id) {
    const api = `/api/v1/repository/reaction.json?id=${id}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => response.json())
      .catch(errorMessage => {
        console.log(errorMessage);
      });
  }

  static fetchSample(id) {
    const api = `/api/v1/repository/sample.json?id=${id}`;
    return fetch(api, { credentials: 'same-origin' })
      .then(response => response.json())
      .catch(errorMessage => {
        console.log(errorMessage);
      });
  }

  static saveComments(id, type, comments) {
    return fetch('/api/v1/repository/reviewing/comments', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type, comments })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static fetchCuration(id) {
    return fetch(`/api/v1/repository/curation.json?id=${id}`, { credentials: 'same-origin' })
      .then((response) => response.json());
  }

  static rerunCuration(id) {
    return fetch('/api/v1/repository/curation/rerun', {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ id }),
    }).then((response) => response.json());
  }

  // type: Reaction, Sample or Container (an analysis). An answer that is not JSON, such as the
  // error page of a proxy that gave up waiting, rejects with an error that carries the HTTP status;
  // no answer at all, such as a dropped connection, with status 0.
  static regenerateThumbnails(type, id) {
    return fetch('/api/v1/repository/thumbnails/regenerate', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ type, id }),
    })
      .catch((failure) => {
        const error = new Error(failure.message);
        error.status = 0;
        throw error;
      })
      .then((response) =>
        response.json().catch(() => {
          const error = new Error(
            `${response.status} ${response.statusText}`.trim(),
          );
          error.status = response.status;
          throw error;
        }),
      );
  }

  static repoReviewPublish(id, type, comment, action, checklist = {}, reviewComments) {
    let api = '';
    if (action === 'Comments') {
      api = '/api/v1/repository/reviewing/comments';
    } else if (action === 'Accept') {
      api = '/api/v1/repository/reviewing/accepted';
    } else if (action === 'Approve') {
      api = '/api/v1/repository/reviewing/approved';
    } else if (action === 'Review') {
      api = '/api/v1/repository/reviewing/reviewed';
    } else if (action === 'Submit') {
      api = '/api/v1/repository/reviewing/submit';
    } else if (action === 'Revert') {
      api = '/api/v1/repository/reviewing/revert';
    } else if (action === 'Decline') {
      api = '/api/v1/repository/reviewing/declined';
    }

    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        id, type, comment, checklist, reviewComments
      })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static fetchReviewSearchOptions(searchType, elementType, state) {
    return fetch(`/api/v1/repository/review_search_options.json?type=${searchType}&element_type=${elementType}&state=${state}`, {
      credentials: 'same-origin'
    }).then(response => response.json())
      .then(json => json)
      .catch((errorMessage) => { console.log(errorMessage); });
  }

  static previewMetadata(id, type) {
    return fetch('/api/v1/repository/metadata/preview', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static userComment(id, type, pageId, pageType, comment) {
    return fetch('/api/v1/repository/comment/user_comment', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type, pageId, pageType, comment })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static reviewerComment(id, type, comment) {
    return fetch('/api/v1/repository/comment/reviewer', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type, comment })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static updateComment(id, type, comments) {
    return fetch('/api/v1/repository/reviewing/comment', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type, comments })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  // Resolves to the server's JSON, or to { error } when the request failed.
  static saveRepoAuthors(params = {}) {
    return fetch('/api/v1/repository/save_repo_authors', {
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
        return { error: 'The authors could not be saved. Please try again.' };
      });
  }

  static zipPreviewMetadata(id, type) {
    const currentTime = Math.floor(Date.now() / 1000);
    const fileName = `metadata_${type}_${id}-${currentTime}.zip`;
    return fetch('/api/v1/repository/metadata/preview_zip', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ id, type })
    }).then((response) => {
      return response.blob();
    }).then((blob) => {
      const a = document.createElement('a');
      a.style = 'display: none';
      document.body.appendChild(a);
      const url = window.URL.createObjectURL(blob);
      a.href = url;
      a.download = fileName;
      a.click();
      window.URL.revokeObjectURL(url);
    }).catch((errorMessage) => {
      console.log(errorMessage);
    });
  }

  static saveReviewLabel(params = {}) {
    return fetch('/api/v1/repository/save_repo_labels', {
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

  static compound(id, data, action = 'request') {
    const api = `/api/v1/repository/compound/${action}`;
    return fetch(api, {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ id, data: data?.xid, xcomp: data?.xcomp })
    }).then(response => {
      if (!response.ok) throw new Error(response.statusText);
      return response.json();
    }).catch((errorMessage) => {
      console.error(errorMessage);
      return {};
    });
  }

  static createNewVersionJobMock(params) {
    return fetch(`/api/v1/repository/create_new_version/`, {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(params)
    })
      .then(response => response.json().catch(() => ({})).then((json) => {
        if (!response.ok || json.error) {
          const notification = {
            title: 'Create new version job fail',
            message: `Error: ${json.error || response.statusText}`,
            level: 'error',
            dismissible: 'button',
            autoDismiss: 6,
            position: 'tr',
            uid: 'create_new_version_job_error',
          };
          NotificationActions.add(notification);
          return null;
        }
        return json;
      }))
      .catch(errorMessage => {
        console.log(errorMessage);
      });
  }

  static quickEntry(payload, analysisEntries = []) {
    const body = new FormData();
    Object.entries(payload).forEach(([key, value]) => {
      if (value === undefined || value === null || value === '') return;
      if (Array.isArray(value)) {
        value.forEach((item) => {
          if (item === undefined || item === null || item === '') return;
          body.append(`${key}[]`, item);
        });
        return;
      }
      body.append(key, value);
    });
    const meta = analysisEntries.map((entry) => ({
      name: entry.name || '',
      type: entry.type || '',
      instrument: entry.instrument || '',
      content: entry.content || '',
      file_count: (entry.files || []).length,
    }));
    if (meta.length > 0) body.append('analyses_meta', JSON.stringify(meta));
    analysisEntries.forEach((entry) => {
      (entry.files || []).forEach((file) => {
        body.append('analyses[]', file, file.name);
      });
    });

    return fetch('/api/v1/repository/quickEntry', {
      credentials: 'same-origin',
      method: 'POST',
      headers: { Accept: 'application/json' },
      body,
    })
      .then(response => {
        if (!response.ok) {
          return response
            .json()
            .catch(() => ({}))
            .then(json => {
              const err = new Error(json.error || response.statusText || 'Request failed');
              err.status = response.status;
              throw err;
            });
        }
        return response.json();
      });
  }
}
