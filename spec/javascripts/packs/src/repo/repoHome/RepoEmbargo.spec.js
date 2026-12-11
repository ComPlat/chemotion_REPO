import React from 'react';
import { configure, shallow } from 'enzyme';
import { describe, it, beforeEach, afterEach } from 'mocha';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import RepoEmbargo from 'src/repo/repoHome/RepoEmbargo';

configure({ adapter: new Adapter() });

const bundle = (id) => ({
  id: id + 100,
  element_id: id,
  state: 'pending',
  taggable_data: { label: `B_${id}` },
});
const bundles = [bundle(1), bundle(2)];

// What EmbargoStore hands its listeners after the first page of a bundle came back.
const listed = (id) => ({
  bundles,
  selectEmbargo: bundle(id),
  selectEmbargoId: id,
  elements: [{ id: id * 10 }],
  page: 1,
});

describe('RepoEmbargo', () => {
  let wrapper;
  let fetchElements;

  beforeEach(() => {
    fetchElements = sinon.stub(EmbargoActions, 'getEmbargoElements');
    sinon.stub(EmbargoFetcher, 'refreshEmbargo').resolves(null);
    wrapper = shallow(<RepoEmbargo />, { disableLifecycleMethods: true });
    wrapper.instance().onChange({ bundles });
  });

  afterEach(() => sinon.restore());

  it('does not fetch again the first page it was handed', () => {
    wrapper.instance().onChange(listed(1));

    expect(wrapper.state('selectEmbargo').element_id).toBe(1);
    expect(fetchElements.called).toBe(false);
  });

  it('settles on a late answer instead of reopening bundles without end', () => {
    wrapper.instance().onChange(listed(2));
    wrapper.instance().onChange(listed(1));

    expect(wrapper.state('selectEmbargo').element_id).toBe(1);
    expect(fetchElements.called).toBe(false);
  });

  it('loads the first page of a bundle a deep link brings without its list', () => {
    wrapper.instance().onChange(listed(1));
    wrapper
      .instance()
      .onChange({
        bundles,
        selectEmbargo: bundle(2),
        selectEmbargoId: 1,
        currentElement: { id: 5 },
      });

    expect(fetchElements.calledOnceWith(2, 1)).toBe(true);
  });
});

// Release only asks for it; the nightly EmbargoReleaseJob publishes the bundle.
describe('RepoEmbargo release button', () => {
  const user = { id: 7 };
  const owned = (taggableData = {}) => ({
    ...bundle(1), published_by: user.id, taggable_data: { label: 'B_1', ...taggableData },
  });
  let wrapper;

  const buttons = () => shallow(<div>{wrapper.instance().renderReleaseButton()}</div>).find('Button');
  const button = (text) => buttons().filterWhere((b) => b.text().includes(text));
  const releaseButton = () => button('Release');

  beforeEach(() => {
    sinon.stub(EmbargoActions, 'getEmbargoElements');
    sinon.stub(EmbargoFetcher, 'refreshEmbargo').resolves(null);
    wrapper = shallow(<RepoEmbargo />, { disableLifecycleMethods: true });
  });

  afterEach(() => sinon.restore());

  it('offers the release once every entry is accepted', () => {
    wrapper.setState({ selectEmbargo: owned(), bundles: [owned()], current_user: user, stateCounts: { accepted: 2 } });

    expect(releaseButton().prop('disabled')).toBe(false);
    expect(releaseButton().text()).toContain('Release');
  });

  it('shows a requested release as scheduled, from the refetched bundle list', () => {
    const request = { requested_by: user.id, scheduled_for: '2026-11-26T22:00:00Z' };
    wrapper.setState({
      selectEmbargo: owned(),
      bundles: [owned({ release_request: request })],
      current_user: user,
      stateCounts: { accepted: 2 },
    });

    expect(button('Release scheduled').prop('disabled')).toBe(true);
    expect(button('Cancel release').exists()).toBe(true);
  });

  it('shows no schedule on a bundle that has been released', () => {
    const request = { requested_by: user.id, scheduled_for: '2026-11-26T22:00:00Z' };
    const released = { ...owned({ release_request: request }), state: 'accepted' };
    wrapper.setState({
      selectEmbargo: released, bundles: [released], current_user: user, stateCounts: { accepted: 2 },
    });

    expect(button('Release scheduled').exists()).toBe(false);
    expect(button('Cancel release').exists()).toBe(false);
  });

  it('takes a scheduled release back', () => {
    const cancel = sinon.stub(EmbargoActions, 'cancelEmbargoRelease');
    const request = { requested_by: user.id, scheduled_for: '2026-11-26T22:00:00Z' };
    wrapper.setState({
      selectEmbargo: owned({ release_request: request }),
      bundles: [owned({ release_request: request })],
      current_user: user,
      stateCounts: { accepted: 2 },
    });

    button('Cancel release').simulate('click');

    expect(cancel.calledOnceWith(1)).toBe(true);
  });
});
