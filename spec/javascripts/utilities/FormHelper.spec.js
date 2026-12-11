import expect from 'expect';

import { submitAsForm } from 'src/utilities/FormHelper';

// These posts go to Rails controllers, which verify the CSRF token. The forms
// are submitted from JS rather than natively, so a hidden authenticity_token
// field in the JSX never reaches the server. Losing this header again would
// break login everywhere except the test environment, which disables forgery
// protection -- no Ruby spec would notice.
describe('submitAsForm', () => {
  let originalFetch;
  let calls;

  beforeEach(() => {
    calls = [];
    originalFetch = global.fetch;
    global.fetch = (url, options) => {
      calls.push({ url, options });
      return Promise.resolve({ status: 200 });
    };

    const meta = document.createElement('meta');
    meta.setAttribute('name', 'csrf-token');
    meta.setAttribute('content', 'a-token');
    document.head.appendChild(meta);
  });

  afterEach(() => {
    global.fetch = originalFetch;
    const meta = document.querySelector('meta[name="csrf-token"]');
    if (meta) meta.remove();
  });

  it('sends the CSRF token as X-CSRF-Token', () => {
    submitAsForm({ url: '/users/sign_in', method: 'POST', form: { login: 'ab' }, prefix: 'user' });

    expect(calls.length).toBe(1);
    expect(calls[0].options.headers['X-CSRF-Token']).toBe('a-token');
  });

  it('still prefixes the form fields and keeps the session cookie', () => {
    submitAsForm({ url: '/users', method: 'PUT', form: { email: 'a@b.c' }, prefix: 'user' });

    expect(calls[0].options.credentials).toBe('same-origin');
    expect(calls[0].options.body.get('user[email]')).toBe('a@b.c');
  });
});
