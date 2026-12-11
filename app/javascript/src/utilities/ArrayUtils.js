import { uniq } from 'lodash';

export default class ArrayUtils {
  static pushUniq(list, value) {
    if (!list.includes(value)) {
      return list.push(value);
    }
  }

  static removeFromListByValue(list, value) {
    let index = list.indexOf(value);

    return this.removeFromListByIndex(list, index);
  }

  static removeFromListByIndex(list, index) {
    if (index != -1) {
      return list.splice(index, 1);
    }else {
      return list;
    }
  }

  static isValInArray(array, value) {
    let index = array.indexOf(value);

    if(index != -1) {
      return true;
    } else {
      return false;
    }
  }

  static isValNotInArray(array, value) {
    return !ArrayUtils.isValInArray(array, value)
  }

  static flatten2D(array_2d) {
    return array_2d.reduce((a, b) => a.concat(b), []);
  }

  static sortArrByIndex(arr) {
    return arr.concat().sort((a, b) => {
      const aIndex = parseInt(a.extended_metadata.index, 10);
      const bIndex = parseInt(b.extended_metadata.index, 10);
      // by index, then by id; unindexed entries come after the indexed ones
      const byId = (parseInt(a.id, 10) || 0) - (parseInt(b.id, 10) || 0);
      if (isNaN(aIndex)) return isNaN(bIndex) ? byId : 1;
      if (isNaN(bIndex)) return -1;
      return aIndex - bIndex || byId;
    });
  }

  static uniqSortById(items) {
    let ids = items.map(a => a.id);
    ids = uniq(ids).sort((a, b) => a - b);
    const output = ids.map(id => (
      items.find(item => item.id === id)
    )).filter(r => r);
    return output;
  }
}
