import React from 'react';
import { configure, mount } from 'enzyme';
import { describe, it, afterEach } from 'mocha';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import FacetGroup from 'src/repo/chemrepo/publicationSearch/FacetGroup';

configure({ adapter: new Adapter() });

// Picked options are remembered across mounts, so every test uses its own ids.
const authors = (props) =>
  React.createElement(FacetGroup, {
    title: 'Authors',
    groupKey: 'authors',
    options: [],
    selected: [],
    onToggle: () => {},
    ...props,
  });

const chipLabels = (wrapper) =>
  wrapper.find('.repo-search-facet-chip-label').map((chip) => chip.text());

const searchFor = (wrapper, value) =>
  wrapper.find('input[type="text"]').simulate('change', { target: { value } });

const flush = () =>
  new Promise((resolve) => {
    setImmediate(resolve);
  });

describe('FacetGroup', () => {
  let wrapper;
  let clock;

  afterEach(() => {
    if (wrapper) wrapper.unmount();
    wrapper = null;
    if (clock) clock.restore();
    clock = null;
  });

  it('names an author found by search after the search is cleared', async () => {
    clock = sinon.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    const onToggle = sinon.spy();
    const fetchSuggestions = sinon
      .stub()
      .resolves([{ value: 532, label: 'Ada Example' }]);
    wrapper = mount(authors({ onToggle, fetchSuggestions, selected: [130] }));

    searchFor(wrapper, 'Ada');
    clock.tick(200);
    await flush();
    wrapper.update();
    wrapper.find('input#repo-search-authors-532').simulate('change');
    expect(onToggle.calledWith('authors', 532)).toBe(true);

    wrapper.setProps({ selected: [130, 532] });
    searchFor(wrapper, '');
    wrapper.update();

    // 130 was never ticked here, so there is nothing to name it by.
    expect(chipLabels(wrapper)).toEqual(['130', 'Ada Example']);
  });

  it('keeps the name when the panel is opened again', () => {
    wrapper = mount(
      authors({
        options: [{ value: 640, label: 'Bea Sample', count: 3 }],
        defaultExpanded: true,
      }),
    );
    wrapper.find('input#repo-search-authors-640').simulate('change');
    wrapper.unmount();

    wrapper = mount(authors({ selected: [640] }));

    expect(chipLabels(wrapper)).toEqual(['Bea Sample']);
  });
});
