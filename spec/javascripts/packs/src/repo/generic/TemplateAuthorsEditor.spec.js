import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import { describe, it, beforeEach } from 'mocha';
import TemplateAuthorsEditor from 'src/repo/generic/TemplateAuthorsEditor';

configure({ adapter: new Adapter() });

const ADA = {
  givenName: 'Ada',
  familyName: 'Lovelace',
  orcid: '0000-0001-2345-6789',
  affiliation: 'KIT, Germany',
  ror_id: '04t3en479',
};
const ALAN = { givenName: 'Alan', familyName: 'Turing', orcid: '', affiliation: 'NPL' };

describe('TemplateAuthorsEditor', () => {
  let onChange;

  const render = (props = {}) => mount(
    React.createElement(TemplateAuthorsEditor, { authors: [], onChange, ...props }),
  );

  beforeEach(() => {
    onChange = sinon.spy();
  });

  // The identifiers link from the value they identify, so there is no separate
  // ROR column.
  it('links the ORCID and the ROR from their own cells', () => {
    const wrapper = render({ authors: [ADA] });

    expect(wrapper.find('a[href="https://orcid.org/0000-0001-2345-6789"]').length).toBe(1);
    expect(wrapper.find('a[href="https://ror.org/04t3en479"]').length).toBe(1);
    expect(wrapper.find('thead th').map((th) => th.text())).not.toContain('ROR');
  });

  // Author order is published order — DataCite keeps creators in sequence.
  it('moves an author down', () => {
    const wrapper = render({ authors: [ADA, ALAN] });

    wrapper.find('button[title="Move this author down"]').at(0).simulate('click');

    expect(onChange.calledOnceWith([ALAN, ADA])).toBe(true);
  });

  it('moves an author up', () => {
    const wrapper = render({ authors: [ADA, ALAN] });

    wrapper.find('button[title="Move this author up"]').at(1).simulate('click');

    expect(onChange.calledOnceWith([ALAN, ADA])).toBe(true);
  });

  it('cannot move the first author up or the last one down', () => {
    const wrapper = render({ authors: [ADA, ALAN] });

    expect(wrapper.find('button[title="Move this author up"]').at(0).prop('disabled')).toBe(true);
    expect(wrapper.find('button[title="Move this author down"]').at(1).prop('disabled')).toBe(true);
  });

  it('removes an author', () => {
    const wrapper = render({ authors: [ADA, ALAN] });

    wrapper.find('button[title="Remove this author"]').at(0).simulate('click');

    expect(onChange.calledOnceWith([ALAN])).toBe(true);
  });
});
