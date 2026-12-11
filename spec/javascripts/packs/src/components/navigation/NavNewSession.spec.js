import expect from 'expect';
import sinon from 'sinon';
import { describe, it, beforeEach, afterEach } from 'mocha';

import { handleLoginSubmit } from 'src/components/navigation/NavNewSession';

describe('handleLoginSubmit', () => {
  let fetchStub;

  beforeEach(() => {
    fetchStub = sinon.stub(global, 'fetch');
  });

  afterEach(() => {
    fetchStub.restore();
  });

  it('shows a cookie error instead of reloading again on a 422 after an expired reload', async () => {
    fetchStub.resolves({ status: 422, redirected: false });

    const result = await handleLoginSubmit({
      form: { login: 'abc', password: 'x' },
      url: '/users/sign_in',
      fromExpired: true,
    });

    expect(result.status).toEqual(422);
    expect(result.html).toContain('alert-danger');
    expect(result.html).toContain('session cookie');
  });
});
