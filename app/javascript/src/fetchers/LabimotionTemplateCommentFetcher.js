import 'whatwg-fetch';

// Template Hub "Leave a comment": mails the comment to the LabIMotion admin and
// the template owner. Requires a logged-in user. `version` names an older
// release (Find a Template); omitted, the comment is on the current version.
export default class LabimotionTemplateCommentFetcher {
  static send(type, identifier, comment, version) {
    return fetch('/api/v1/labimotion_template_comment', {
      credentials: 'same-origin',
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ type, identifier, comment, version }),
    }).then((response) =>
      response
        .json()
        // An unhandled server error answers with an HTML page, not JSON.
        .catch(() => null)
        .then((body) => {
          if (!response.ok)
            throw new Error(
              (body && body.error) || `Request failed (${response.status})`,
            );
          return body;
        }),
    );
  }
}
