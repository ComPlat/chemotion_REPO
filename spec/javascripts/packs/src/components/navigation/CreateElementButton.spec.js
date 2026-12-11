import React from 'react';
import expect from 'expect';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import { describe, it, afterEach } from 'mocha';

import CreateElementButton from 'src/components/navigation/CreateElementButton';
import UIStore from 'src/stores/alt/stores/UIStore';

configure({ adapter: new Adapter() });

describe('CreateElementButton', () => {
  const originalCollection = UIStore.state.currentCollection;
  let wrapper;

  afterEach(() => {
    wrapper?.unmount();
    UIStore.state.currentCollection = originalCollection;
  });

  const toggle = (currentCollection) => {
    UIStore.state.currentCollection = currentCollection;
    wrapper = mount(<CreateElementButton />);
    return wrapper.find('button.create-element-button');
  };

  // The menu items read currentCollection.id, so an enabled-looking button
  // without a collection opened a menu that crashed on click.
  it('disables the Create toggle when there is no current collection', () => {
    expect(toggle(null).prop('disabled')).toBe(true);
  });

  it('enables it in a writable collection', () => {
    expect(toggle({ id: 1, label: 'Mine', is_shared: false }).prop('disabled')).toBe(false);
  });
});
