import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import { describe, it, beforeEach } from 'mocha';
import TemplateReferencesEditor, { sanitizeDoi } from 'src/repo/generic/TemplateReferencesEditor';

configure({ adapter: new Adapter() });

describe('TemplateReferencesEditor', () => {
  let onChange;

  const render = (references = []) => mount(
    React.createElement(TemplateReferencesEditor, { references, onChange }),
  );

  const doiField = (wrapper) => wrapper.find('input[aria-label="Reference DOI"]');
  const titleField = (wrapper) => wrapper.find('input[aria-label="Reference title"]');
  const addButton = (wrapper) => wrapper.find('button').filterWhere((b) => b.text().includes('Add'));

  beforeEach(() => {
    onChange = sinon.spy();
  });

  describe('sanitizeDoi', () => {
    it('reduces a resolver URL or doi: prefix to the bare DOI', () => {
      expect(sanitizeDoi('https://dx.doi.org/10.1000/abc')).toBe('10.1000/abc');
      expect(sanitizeDoi(' doi:10.1000/abc ')).toBe('10.1000/abc');
      expect(sanitizeDoi('10.1000/abc')).toBe('10.1000/abc');
    });

    it('rejects anything that is not a DOI', () => {
      expect(sanitizeDoi('not-a-doi')).toBe(null);
      expect(sanitizeDoi('')).toBe(null);
      expect(sanitizeDoi(undefined)).toBe(null);
    });
  });

  it('adds a reference, storing the bare DOI', () => {
    const wrapper = render();

    doiField(wrapper).simulate('change', { target: { value: 'https://dx.doi.org/10.1000/abc' } });
    titleField(wrapper).simulate('change', { target: { value: ' A paper ' } });
    addButton(wrapper).simulate('click');

    expect(onChange.calledOnceWith([{ doi: '10.1000/abc', title: 'A paper' }])).toBe(true);
  });

  it('appends to the references already there', () => {
    const wrapper = render([{ doi: '10.1000/abc', title: '' }]);

    doiField(wrapper).simulate('change', { target: { value: '10.1000/def' } });
    addButton(wrapper).simulate('click');

    expect(onChange.firstCall.args[0]).toEqual([
      { doi: '10.1000/abc', title: '' },
      { doi: '10.1000/def', title: '' },
    ]);
  });

  it('refuses a value that is not a DOI', () => {
    const wrapper = render();

    doiField(wrapper).simulate('change', { target: { value: 'not-a-doi' } });

    expect(addButton(wrapper).prop('disabled')).toBe(true);
  });

  it('refuses a DOI that is already on the list', () => {
    const wrapper = render([{ doi: '10.1000/abc', title: '' }]);

    doiField(wrapper).simulate('change', { target: { value: '10.1000/abc' } });

    expect(addButton(wrapper).prop('disabled')).toBe(true);
    expect(wrapper.text()).toContain('already on the list');
  });

  it('removes a reference', () => {
    const wrapper = render([{ doi: '10.1000/abc', title: '' }, { doi: '10.1000/def', title: '' }]);

    wrapper.find('tbody button').at(0).simulate('click');

    expect(onChange.calledOnceWith([{ doi: '10.1000/def', title: '' }])).toBe(true);
  });
});
