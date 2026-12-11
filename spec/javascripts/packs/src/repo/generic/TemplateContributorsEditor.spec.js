import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import { describe, it, beforeEach } from 'mocha';
import TemplateContributorsEditor from 'src/repo/generic/TemplateContributorsEditor';

configure({ adapter: new Adapter() });

const AUTHORS = [{ givenName: 'Ada', familyName: 'Lovelace', affiliation: 'KIT' }];
const HOPPER = {
  givenName: 'Grace',
  familyName: 'Hopper',
  orcid: '0000-0002-1825-0097',
  affiliation: 'Yale',
  ror_id: '04t3en479',
  contributorType: 'Researcher',
};

describe('TemplateContributorsEditor', () => {
  let onChange;

  const render = (props = {}) => mount(
    React.createElement(TemplateContributorsEditor, {
      contributors: [], authors: AUTHORS, onChange, ...props,
    }),
  );

  const buttonLabelled = (wrapper, text) => wrapper.find('button').filterWhere((b) => b.text() === text);

  beforeEach(() => {
    onChange = sinon.spy();
  });

  it('starts with no contributors — they are optional', () => {
    const wrapper = render();

    expect(wrapper.find('tbody select').length).toBe(0);
    expect(wrapper.text()).toContain('No contributors');
  });

  // Same table as the authors: everyone is picked from a record, so only the
  // role is editable — there is no blank row to type into.
  it('shows a contributor without making their details editable', () => {
    const wrapper = render({ contributors: [HOPPER] });

    expect(wrapper.find('tbody input').length).toBe(0);
    expect(wrapper.text()).toContain('Grace');
    expect(wrapper.text()).toContain('Hopper');
  });

  // The identifiers link from the value they identify, so there is no separate
  // ROR column.
  it('links the ORCID and the ROR from their own cells', () => {
    const wrapper = render({ contributors: [HOPPER] });

    expect(wrapper.find('a[href="https://orcid.org/0000-0002-1825-0097"]').length).toBe(1);
    expect(wrapper.find('a[href="https://ror.org/04t3en479"]').length).toBe(1);
    expect(wrapper.find('thead th').map((th) => th.text())).not.toContain('ROR');
  });

  it('moves a contributor down, and back up', () => {
    const second = { ...HOPPER, givenName: 'Alan', familyName: 'Turing' };
    const wrapper = render({ contributors: [HOPPER, second] });

    wrapper.find('button[title="Move this contributor down"]').at(0).simulate('click');
    expect(onChange.firstCall.args[0]).toEqual([second, HOPPER]);

    wrapper.find('button[title="Move this contributor up"]').at(1).simulate('click');
    expect(onChange.secondCall.args[0]).toEqual([second, HOPPER]);
  });

  it('cannot move the first contributor up or the last one down', () => {
    const wrapper = render({ contributors: [HOPPER, { ...HOPPER, familyName: 'Turing' }] });

    expect(wrapper.find('button[title="Move this contributor up"]').at(0).prop('disabled')).toBe(true);
    expect(wrapper.find('button[title="Move this contributor down"]').at(1).prop('disabled')).toBe(true);
  });

  it('picks the DataCite role per contributor', () => {
    const wrapper = render({ contributors: [HOPPER] });

    wrapper.find('select[aria-label="Role 1"]').simulate('change', { target: { value: 'Supervisor' } });

    expect(onChange.calledOnceWith([{ ...HOPPER, contributorType: 'Supervisor' }])).toBe(true);
  });

  it('changes the role of only the contributor picked', () => {
    const second = { ...HOPPER, givenName: 'Alan', familyName: 'Turing' };
    const wrapper = render({ contributors: [HOPPER, second] });

    wrapper.find('select[aria-label="Role 2"]').simulate('change', { target: { value: 'Editor' } });

    expect(onChange.firstCall.args[0]).toEqual([HOPPER, { ...second, contributorType: 'Editor' }]);
  });

  it('removes a contributor', () => {
    const second = { ...HOPPER, familyName: 'Turing' };
    const wrapper = render({ contributors: [HOPPER, second] });

    wrapper.find('button[title="Remove this contributor"]').at(0).simulate('click');

    expect(onChange.calledOnceWith([second])).toBe(true);
  });

  // The point of splitting contributors out of the authors table: someone
  // credited here need not appear among the creators.
  it('adds an author as a contributor, defaulting the role to Researcher', () => {
    const wrapper = render({ contributors: [HOPPER] });

    wrapper.find('Select').props().onChange({ person: AUTHORS[0] });

    const list = onChange.firstCall.args[0];
    expect(list.length).toBe(2);
    expect(list[1]).toEqual({ ...AUTHORS[0], contributorType: 'Researcher' });
  });

  it('appends the current user without replacing the contributors already there', () => {
    const currentUser = { id: 1, first_name: 'Ada', last_name: 'Lovelace' };
    const wrapper = render({ contributors: [HOPPER], currentUser });

    buttonLabelled(wrapper, 'Add me').simulate('click');

    const list = onChange.firstCall.args[0];
    expect(list.length).toBe(2);
    expect(list[0]).toEqual(HOPPER);
    expect(list[1].familyName).toBe('Lovelace');
    expect(list[1].contributorType).toBe('Researcher');
  });

  it('will not add the same person twice', () => {
    const currentUser = { id: 1, first_name: 'Grace', last_name: 'Hopper' };
    const wrapper = render({ contributors: [HOPPER], currentUser });

    expect(buttonLabelled(wrapper, 'Add me').prop('disabled')).toBe(true);
  });
});
