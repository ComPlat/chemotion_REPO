import expect from 'expect';
import LabimotionTemplateCommentFetcher from 'src/fetchers/LabimotionTemplateCommentFetcher';

// The fetcher calls the bare `fetch` identifier, so a stub on the global is enough.
const response = (status, json) =>
  Promise.resolve({
    ok: status < 400,
    status,
    json,
  });

describe('LabimotionTemplateCommentFetcher.send', () => {
  const originalFetch = global.fetch;

  afterEach(() => {
    global.fetch = originalFetch;
  });

  it('resolves with the body on success', async () => {
    global.fetch = () => response(201, () => Promise.resolve({ sent: true }));

    const body = await LabimotionTemplateCommentFetcher.send(
      'element',
      'tpl-1',
      'Hi',
    );

    expect(body).toEqual({ sent: true });
  });

  it('rejects with the API error message', async () => {
    global.fetch = () =>
      response(400, () => Promise.resolve({ error: 'comment is empty' }));

    await expect(
      LabimotionTemplateCommentFetcher.send('element', 'tpl-1', ''),
    ).rejects.toThrow('comment is empty');
  });

  it('rejects with the status when the error body is not JSON', async () => {
    global.fetch = () =>
      response(500, () =>
        Promise.reject(new SyntaxError("Unexpected token '<'")),
      );

    await expect(
      LabimotionTemplateCommentFetcher.send('element', 'tpl-1', 'Hi'),
    ).rejects.toThrow('Request failed (500)');
  });

  it('posts the commented version', async () => {
    let sent;
    global.fetch = (url, options) => {
      sent = JSON.parse(options.body);
      return response(201, () => Promise.resolve({ sent: true }));
    };

    await LabimotionTemplateCommentFetcher.send('segment', 'tpl-1', 'Hi', '0.10');

    expect(sent).toEqual({
      type: 'segment',
      identifier: 'tpl-1',
      comment: 'Hi',
      version: '0.10',
    });
  });
});
