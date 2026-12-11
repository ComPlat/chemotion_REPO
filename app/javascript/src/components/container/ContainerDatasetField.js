import React, { Component } from 'react';
import PropTypes from 'prop-types';
import {
  Button, ButtonToolbar, OverlayTrigger, Tooltip
} from 'react-bootstrap';
import { DropTarget } from 'react-dnd';
import ColoredOverlay from 'src/components/common/ColoredOverlay';
import { targetContainerDataField } from 'src/utilities/DndConst';
import AttachmentFetcher from 'src/fetchers/AttachmentFetcher';
// On published (public) pages the AttachmentFetcher routes are authenticated and
// fail for anonymous visitors, so downloads go through the public counterparts.
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';
import { absOlsTermId } from 'chem-generic-ui';
import { GenericDSMisType } from 'src/apps/generic/Utils';

class ContainerDatasetField extends Component {
  removeButton(datasetContainer) {
    const { readOnly, handleRemove, disabled } = this.props;
    if (readOnly) {
      return null;
    }
    return (
      <Button
        size="xxsm"
        variant="danger"
        onClick={() => handleRemove(datasetContainer)}
        disabled={disabled}
        aria-label="remove dataset"
      >
        <i className="fa fa-trash-o" aria-hidden="true" />
      </Button>
    );
  }

  render() {
    const {
      connectDropTarget, isOver, canDrop, datasetContainer, handleUndo, kind,
      handleModalOpen, disabled, isPublic
    } = this.props;
    const downloadZip = isPublic
      ? () => PublicFetcher.downloadZip(datasetContainer.id)
      : () => AttachmentFetcher.downloadZip(datasetContainer.id);
    const downloadDataset = isPublic
      ? () => PublicFetcher.downloadDataset(datasetContainer.id)
      : () => AttachmentFetcher.downloadDataset(datasetContainer.id);
    if (datasetContainer.is_deleted) {
      return (
        <div className="d-flex">
          <strike>{datasetContainer.name}</strike>
          <Button
            className="ms-auto"
            size="sm"
            variant="danger"
            onClick={() => handleUndo(datasetContainer)}
            disabled={disabled}
            aria-label="restore dataset"
          >
            <i className="fa fa-undo" aria-hidden="true" />
          </Button>
        </div>
      );
    }
    const gdsDownload = (datasetContainer.dataset == null
      || typeof datasetContainer.dataset === 'undefined') ? (<span />) : (
      <OverlayTrigger placement="top" overlay={<Tooltip id="download metadata">download metadata</Tooltip>}>
        <Button
          size="xxsm"
          variant="success"
          onClick={downloadDataset}
          aria-label="download metadata"
        >
          <i className="fa fa-download" aria-hidden="true" />
        </Button>
      </OverlayTrigger>
    );
    return connectDropTarget(
      <div className="d-flex justify-content-between">
        {datasetContainer.dataset && datasetContainer.dataset.klass_ols !== absOlsTermId(kind)
          ? <GenericDSMisType /> : null}
        {/* eslint-disable-next-line jsx-a11y/anchor-is-valid, jsx-a11y/click-events-have-key-events, jsx-a11y/no-static-element-interactions */}
        <a onClick={() => handleModalOpen(datasetContainer)} role="button" className="text-primary text-decoration-none">
          {datasetContainer.name || 'new'}
        </a>
        <div className="ms-auto">
          <ButtonToolbar>
            {gdsDownload}
            <OverlayTrigger placement="top" overlay={<Tooltip id="download data">download data + metadata</Tooltip>}>
              <Button size="xxsm" variant="info" onClick={downloadZip} aria-label="download data and metadata">
                <i className="fa fa-download" aria-hidden="true" />
              </Button>
            </OverlayTrigger>
            {this.removeButton(datasetContainer)}
          </ButtonToolbar>
        </div>
        {isOver && canDrop && <ColoredOverlay color="green" />}
      </div>
    );
  }
}

ContainerDatasetField.propTypes = {
  isOver: PropTypes.bool.isRequired,
  canDrop: PropTypes.bool.isRequired,
  readOnly: PropTypes.bool,
  handleRemove: PropTypes.func,
  disabled: PropTypes.bool,
  connectDropTarget: PropTypes.func.isRequired,
  datasetContainer: PropTypes.shape({
    is_deleted: PropTypes.bool,
    name: PropTypes.string,
    dataset: PropTypes.object,
    id: PropTypes.number,
  }).isRequired,
  handleUndo: PropTypes.func.isRequired,
  kind: PropTypes.string,
  handleModalOpen: PropTypes.func.isRequired,
  isPublic: PropTypes.bool,
};

ContainerDatasetField.defaultProps = {
  readOnly: false,
  handleRemove: () => {},
  disabled: false,
  isPublic: false,
};

export default DropTarget(
  targetContainerDataField.dropTargetTypes,
  targetContainerDataField.dataTarget,
  targetContainerDataField.collectTarget
)(ContainerDatasetField);
