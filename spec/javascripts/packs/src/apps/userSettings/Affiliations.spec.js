import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import { describe, it, beforeEach, afterEach } from 'mocha';
import Affiliations from 'src/apps/userSettings/Affiliations';

configure({ adapter: new Adapter() });

const ROW = {
  id: 3,
  organization: 'KIT',
  department: 'IBCS',
  group: null,
  country: 'Germany',
  from: '2024-03-01',
  to: null,
};

const flush = () =>
  new Promise((resolve) => {
    setTimeout(resolve, 0);
  });

// The repository admin view reuses this editor for another user by passing its own fetcher.
describe('Affiliations with a fetcher', () => {
  const originalFetch = global.fetch;
  let fetcher;

  beforeEach(() => {
    // The organization/department suggestions still come from the public endpoint.
    global.fetch = () =>
      Promise.resolve({
        ok: true,
        json: () => Promise.resolve({ countries: [], organizations: {} }),
      });
    fetcher = {
      getAll: sinon.stub().resolves([ROW]),
      create: sinon.stub().resolves({}),
      update: sinon.stub().rejects(new Error('400 Invalid date')),
      remove: sinon.stub().resolves(null),
    };
  });

  afterEach(() => {
    global.fetch = originalFetch;
  });

  const render = async () => {
    const wrapper = mount(
      <Affiliations fetcher={fetcher} title="Affiliations of Ada Lovelace" />,
    );
    await flush();
    wrapper.update();
    return wrapper;
  };

  it("lists the fetcher's rows under the given title", async () => {
    const wrapper = await render();

    expect(fetcher.getAll.calledOnce).toBe(true);
    expect(wrapper.find('h3').text()).toBe('Affiliations of Ada Lovelace');
    expect(wrapper.find('tbody tr').length).toBe(1);
    expect(wrapper.find('tbody tr td').at(1).text()).toBe('KIT');
  });

  it('keeps a row that failed to save open for correction', async () => {
    const wrapper = await render();

    wrapper.find('tbody tr i.fa-edit').closest('button').simulate('click');
    wrapper.find('tbody tr i.fa-save').closest('button').simulate('click');
    await flush();
    wrapper.update();

    expect(fetcher.getAll.calledOnce).toBe(true);
    expect(wrapper.find('tbody tr i.fa-save').length).toBe(1);
  });

  it('saves through the fetcher and shows its error', async () => {
    const wrapper = await render();

    wrapper.find('tbody tr i.fa-edit').closest('button').simulate('click');
    wrapper.find('tbody tr i.fa-save').closest('button').simulate('click');
    await flush();
    wrapper.update();

    expect(fetcher.update.calledOnce).toBe(true);
    expect(fetcher.update.firstCall.args[0]).toMatchObject({
      id: 3,
      organization: 'KIT',
    });
    expect(wrapper.find('.alert-danger').text()).toContain('400 Invalid date');
  });

  it('removes through the fetcher', async () => {
    const wrapper = await render();

    wrapper.find('tbody tr i.fa-trash-o').closest('button').simulate('click');
    await flush();

    expect(fetcher.remove.calledOnceWith(3)).toBe(true);
  });
});

describe("Affiliations on the user's own page", () => {
  const originalFetch = global.fetch;

  const jsonResponse = (status, body) =>
    Promise.resolve({
      ok: status < 400,
      status,
      statusText: `status ${status}`,
      json: () => Promise.resolve(body),
    });

  afterEach(() => {
    global.fetch = originalFetch;
  });

  const saveFirstRow = async (putResponse) => {
    global.fetch = (url, options = {}) => {
      if (options.method === 'PUT') return putResponse();
      if (url === '/api/v1/affiliations/') return jsonResponse(200, [ROW]);
      return jsonResponse(200, { countries: [], organizations: {} });
    };
    const wrapper = mount(<Affiliations />);
    await flush();
    wrapper.update();
    wrapper.find('tbody tr i.fa-edit').closest('button').simulate('click');
    wrapper.find('tbody tr i.fa-save').closest('button').simulate('click');
    await flush();
    wrapper.update();
    return wrapper;
  };

  it('shows the error of a rejected save', async () => {
    const wrapper = await saveFirstRow(() =>
      jsonResponse(400, { error: 'organization is empty' }),
    );

    expect(wrapper.find('.alert-danger').text()).toContain(
      'organization is empty',
    );
  });

  it('shows the error of a failed request', async () => {
    const wrapper = await saveFirstRow(() =>
      Promise.reject(new TypeError('Failed to fetch')),
    );

    expect(wrapper.find('.alert-danger').text()).toContain('Failed to fetch');
  });

  it('shows the status of a failure without a message', async () => {
    // HTTP/2 responses carry no status text, and a proxy error page is no JSON.
    const wrapper = await saveFirstRow(() =>
      Promise.resolve({
        ok: false,
        status: 502,
        statusText: '',
        json: () => Promise.reject(new SyntaxError('not JSON')),
      }),
    );

    expect(wrapper.find('.alert-danger').text()).toContain(
      'Request failed (502)',
    );
  });
});
