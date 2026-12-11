import React from 'react';
import { act } from 'react-dom/test-utils';
import { configure, mount } from 'enzyme';
import {
  describe, it, beforeEach, afterEach
} from 'mocha';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import Select from 'react-select';
import EmbargoReleaseModal from 'src/repo/chemrepo/common/EmbargoReleaseModal';
import EmbargoBundleModal from 'src/repo/chemrepo/common/EmbargoBundleModal';
import { EmbargoCom } from 'src/repo/repoHome/common/embargo';

configure({ adapter: new Adapter() });

const button = (wrapper, text) => wrapper.find('button').filterWhere((b) => b.text() === text);

describe('EmbargoReleaseModal', () => {
  let onConfirm;
  let wrapper;

  beforeEach(() => { onConfirm = sinon.spy(); });
  afterEach(() => { if (wrapper) wrapper.unmount(); });

  const render = (props) => {
    wrapper = mount(
      <EmbargoReleaseModal show bundleLabel="AB_2026-10-16" onHide={() => {}} onConfirm={onConfirm} {...props} />
    );
  };

  it('states the licence the bundle is released with', () => {
    render({ license: 'CC BY-SA' });

    expect(wrapper.find('strong').text()).toBe('CC BY-SA');
    button(wrapper, 'Release').simulate('click');
    expect(onConfirm.calledOnce).toBe(true);
  });

  it('treats a bundle without a licence as No License', () => {
    render({ license: null });

    expect(wrapper.find('strong').text()).toBe('No License');
  });

  it('offers no licence choice', () => {
    render({ license: 'CC BY' });

    expect(wrapper.find(Select).exists()).toBe(false);
  });
});

describe('EmbargoBundleModal', () => {
  let onConfirm;
  let wrapper;
  const bundles = [{ element_id: 7, taggable_data: { label: 'AB_2026-10-15' } }];

  beforeEach(() => {
    onConfirm = sinon.spy();
    wrapper = mount(
      <EmbargoBundleModal show onHide={() => {}} element={{ type: 'Sample', title: 'S' }} bundles={bundles} onConfirm={onConfirm} />
    );
  });
  afterEach(() => wrapper.unmount());

  const pick = (option) => {
    act(() => { wrapper.find(Select).prop('onChange')(option); });
    wrapper.update();
  };

  it('asks no licence for a new bundle', () => {
    pick({ value: '0', label: 'new' });

    expect(wrapper.find(Select).length).toBe(1);
    button(wrapper, 'Move Embargoed Bundle').simulate('click');
    expect(onConfirm.calledOnceWith(sinon.match({ value: '0' }))).toBe(true);
  });

  it('passes the chosen bundle on', () => {
    pick({ value: 7, label: 'AB_2026-10-15' });

    button(wrapper, 'Move Embargoed Bundle').simulate('click');
    expect(onConfirm.calledOnceWith(sinon.match({ value: 7 }))).toBe(true);
  });
});

describe('EmbargoCom', () => {
  const render = (selectedValue) => mount(
    <EmbargoCom
      selectedValue={selectedValue}
      onEmbargoChange={() => {}}
      selectedLicense="CC BY"
      onLicenseChange={() => {}}
      onCC0ConsentChange={() => {}}
    />
  );
  const note = 'An embargo bundle takes the most restrictive licence of its submissions.';

  it('explains the bundle licence when a bundle is chosen', () => {
    const wrapper = render('0');

    expect(wrapper.text()).toContain(note);
    wrapper.unmount();
  });

  it('says nothing about it without a bundle', () => {
    const wrapper = render('-1');

    expect(wrapper.text()).not.toContain(note);
    wrapper.unmount();
  });
});
