/* eslint-disable react/forbid-prop-types */
import React, { Component } from 'react';
import PropTypes from 'prop-types';
import NMRiumDisplayer from 'src/components/nmriumWrapper/NMRiumDisplayer';
import Sample from 'src/models/Sample';
import SpectraStore from 'src/stores/alt/stores/SpectraStore';
import ViewSpectra from 'src/apps/mydb/elements/details/ViewSpectra';

// ViewSpectra and NMRiumDisplayer render their modal off a single global
// SpectraStore flag, so every mounted instance opens at once. A reaction detail
// shows the reaction and all of its products on one page: mounting a pair per
// product meant a two-product reaction opened two spectra editors, which share
// the editor's DOM ids - the one on top ended up with an empty chart and the
// other product's structure next to it.
//
// Mount a single pair for the whole detail instead, pointed at whichever
// element the spectra that were just loaded belong to; BuildSpcInfos stamps
// that element's id onto every spcInfo as idSp. A published sample page has
// the same shape: one panel per published version, all sharing one viewer.
class RepoSpectraViewers extends Component {
  constructor(props) {
    super(props);
    this.state = { spcInfos: SpectraStore.getState().spcInfos || [] };
    this.onStoreChange = this.onStoreChange.bind(this);
  }

  componentDidMount() {
    SpectraStore.listen(this.onStoreChange);
  }

  componentWillUnmount() {
    SpectraStore.unlisten(this.onStoreChange);
  }

  onStoreChange({ spcInfos }) {
    this.setState({ spcInfos: spcInfos || [] });
  }

  // Falls back to the element itself, which covers its own analyses and keeps
  // the editor reachable if the loaded spectra match none of the samples.
  targetElement() {
    const { element, samples } = this.props;
    const { spcInfos } = this.state;
    const idSp = (spcInfos.find(si => si?.idSp != null) || {}).idSp;
    const match = idSp == null ? null : (samples || []).find(s => s.id === idSp);
    return match ? new Sample(match) : element;
  }

  render() {
    const target = this.targetElement();
    if (!target) return null;

    return (
      <>
        <NMRiumDisplayer
          sample={target}
          handleSampleChanged={() => {}}
          handleSubmit={() => {}}
          readOnly
        />
        <ViewSpectra
          sample={target}
          handleSampleChanged={() => {}}
          handleSubmit={() => {}}
          isPublic
        />
      </>
    );
  }
}

RepoSpectraViewers.propTypes = {
  element: PropTypes.object,
  samples: PropTypes.array,
};

RepoSpectraViewers.defaultProps = {
  element: null,
  samples: [],
};

export default RepoSpectraViewers;
