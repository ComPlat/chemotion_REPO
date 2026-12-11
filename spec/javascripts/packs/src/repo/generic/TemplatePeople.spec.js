import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import { describe, it } from 'mocha';
import { PersonList, contributorsOf, personName } from 'src/repo/generic/TemplatePeople';
import { moveItem } from 'src/repo/generic/templatePersons';

configure({ adapter: new Adapter() });

const HOPPER = {
  givenName: 'Grace',
  familyName: 'Hopper',
  orcid: '0000-0002-1825-0097',
  affiliation: 'Yale, US',
  ror_id: '03v76x132',
  contributorType: 'Supervisor',
};

describe('TemplatePeople', () => {
  describe('personName', () => {
    it('reads both the camelCase and snake_case keys', () => {
      expect(personName(HOPPER)).toBe('Grace Hopper');
      expect(personName({ given_name: 'Ada', family_name: 'Lovelace' })).toBe('Ada Lovelace');
      expect(personName(null)).toBe('');
    });
  });

  describe('moveItem', () => {
    it('moves an entry without disturbing the rest', () => {
      expect(moveItem(['a', 'b', 'c'], 0, 1)).toEqual(['b', 'a', 'c']);
      expect(moveItem(['a', 'b', 'c'], 2, 1)).toEqual(['a', 'c', 'b']);
    });

    it('leaves the list alone for a move past either end', () => {
      const list = ['a', 'b'];

      expect(moveItem(list, 0, -1)).toBe(list);
      expect(moveItem(list, 1, 2)).toBe(list);
      expect(moveItem(list, 1, 1)).toBe(list);
    });
  });

  describe('contributorsOf', () => {
    it('reads the list', () => {
      expect(contributorsOf({ contributors: [HOPPER] })).toEqual([HOPPER]);
    });

    // Templates and DOI snapshots written before contributors became a list.
    it('reads a single legacy contributor as a one-entry list', () => {
      expect(contributorsOf({ contributor: HOPPER })).toEqual([HOPPER]);
    });

    it('is empty when there is none, whichever shape', () => {
      expect(contributorsOf({})).toEqual([]);
      expect(contributorsOf({ contributors: [] })).toEqual([]);
      expect(contributorsOf({ contributor: null })).toEqual([]);
      expect(contributorsOf(null)).toEqual([]);
    });

    it('drops nameless entries', () => {
      expect(contributorsOf({ contributors: [{ orcid: 'x' }, HOPPER] })).toEqual([HOPPER]);
    });
  });

  describe('PersonList', () => {
    it('shows the identifiers that make a person resolvable', () => {
      const wrapper = mount(React.createElement(PersonList, { people: [HOPPER] }));

      expect(wrapper.text()).toContain('Grace Hopper');
      expect(wrapper.text()).toContain('Yale, US');
      expect(wrapper.find('a[href="https://orcid.org/0000-0002-1825-0097"]').length).toBe(1);
      expect(wrapper.find('a[href="https://ror.org/03v76x132"]').length).toBe(1);
    });

    it('appends the DataCite role only when asked', () => {
      const withRole = mount(React.createElement(PersonList, { people: [HOPPER], withRole: true }));
      const without = mount(React.createElement(PersonList, { people: [HOPPER] }));

      expect(withRole.text()).toContain('(Supervisor)');
      expect(without.text()).not.toContain('Supervisor');
    });

    it('renders nothing without a named person', () => {
      expect(mount(React.createElement(PersonList, { people: [{ orcid: 'x' }] })).html()).toBe(null);
    });

    // An empty ORCID must not become a link to https://orcid.org/.
    it('omits the ORCID link when there is no ORCID', () => {
      const wrapper = mount(React.createElement(PersonList, {
        people: [{ givenName: 'Ada', familyName: 'Lovelace', orcid: '' }],
      }));

      expect(wrapper.find('a').length).toBe(0);
    });
  });
});
