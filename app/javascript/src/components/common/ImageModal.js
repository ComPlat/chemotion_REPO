/* eslint-disable react/destructuring-assignment */
import React, { Component } from 'react';
import PropTypes from 'prop-types';
import {
  Modal, Button, OverlayTrigger, Tooltip
} from 'react-bootstrap';
import AttachmentFetcher from 'src/fetchers/AttachmentFetcher';
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';
import UserStore from 'src/stores/alt/stores/UserStore';
import { stopEvent } from 'src/utilities/DomHelper';
import {
  fetchImageSrcByAttachmentId,
  onThumbnailsRefreshed,
} from 'src/utilities/imageHelper';
import createThumbnailLoader from 'src/utilities/thumbnailLoader';
import filePlaceholderSrc, { noPreviewImageSrc } from 'src/utilities/filePlaceholder';

// Guests hit the public endpoint, which has no bulk counterpart, so this loader
// only caches and de-duplicates: the same attachment is fetched once per
// session no matter how often its ImageModal remounts.
const fetchPublicThumbnailSrc = createThumbnailLoader({
  fetchOne: id => PublicFetcher.fetchThumbnail(id),
});

const PDF_TYPE = 'application/pdf';

// A server that cannot name the file's type sends one of these, and a blob
// typed that way is neither a renderable image nor something an iframe will
// display - it offers a download instead. The filename is the only hint left.
const GENERIC_BLOB_TYPES = ['', 'application/octet-stream', 'binary/octet-stream'];

// Re-wraps a generically typed PDF so the iframe branch can render it; anything
// else is passed through untouched.
const resolvePreview = (result, filename) => {
  const type = result.type || '';
  const looksLikePdf = GENERIC_BLOB_TYPES.includes(type) && /\.pdf$/i.test(filename || '');
  if (!looksLikePdf || !result.blob) {
    return { fetchSrc: result.data, isPdf: type === PDF_TYPE };
  }
  URL.revokeObjectURL(result.data);
  const typedBlob = new Blob([result.blob], { type: PDF_TYPE });
  return { fetchSrc: URL.createObjectURL(typedBlob), isPdf: true };
};

export default class ImageModal extends Component {
  constructor(props) {
    super(props);
    this.state = {
      fetchSrc: '',
      showModal: false,
      isPdf: false,
      thumbnail: '',
      // A stand-in rather than a picture of the file; not worth enlarging.
      isPlaceholder: false,
    };

    this.fetchImage = this.fetchImage.bind(this);
    this.handleModalClose = this.handleModalClose.bind(this);
    this.handleModalShow = this.handleModalShow.bind(this);
    this.handleImageError = this.handleImageError.bind(this);
    this.fetchImageThumbnail = this.fetchImageThumbnail.bind(this);
  }

  componentDidMount() {
    this.fetchImageThumbnail();
    // A thumbnail rebuilt on the server keeps the attachment's id and updated_at,
    // so componentDidUpdate cannot see it. The id may come as a string or a number.
    this.stopRefreshListener = onThumbnailsRefreshed((ids) => {
      const id = this.props.attachment?.id;
      if (id != null && ids.map(String).includes(String(id))) {
        this.fetchImageThumbnail();
      }
    });
  }

  componentDidUpdate(prevProps) {
    const { attachment, hasFiles } = this.props;
    // A saved annotation keeps the id but changes updated_at, and the image
    // endpoint then serves the annotated version.
    if (attachment?.id !== prevProps.attachment?.id || attachment?.updated_at !== prevProps.attachment?.updated_at) {
      this.fetchImageThumbnail();
    } else if (!attachment && hasFiles !== prevProps.hasFiles) {
      // A first file without thumbnail turns "no attachment" into "no preview image".
      this.fetchImageThumbnail();
    }
  }

  componentWillUnmount() {
    if (this.stopRefreshListener) this.stopRefreshListener();
    const { fetchSrc } = this.state;
    if (fetchSrc?.startsWith('blob:')) URL.revokeObjectURL(fetchSrc);
  }

  handleModalClose(e) {
    stopEvent(e);
    this.setState({ showModal: false });
  }

  handleModalShow(e) {
    stopEvent(e);
    this.fetchImage();
    this.setState({ showModal: true });
  }

  handleImageError() {
    this.replaceFetchSrc({ fetchSrc: '/images/wild_card/not_available.svg' });
  }

  // Each open mints a new URL; the previous one is revoked only once its
  // replacement is in state. Revoking it first would let a reopened modal
  // render the dead URL and flash "not available" while the download runs.
  replaceFetchSrc(next) {
    const { fetchSrc } = this.state;
    this.setState(next);
    if (fetchSrc !== next.fetchSrc && fetchSrc?.startsWith('blob:')) URL.revokeObjectURL(fetchSrc);
  }

  fetchImage() {
    const { attachment } = this.props;
    // Both fetchers need an id: AttachmentFetcher throws without one and
    // PublicFetcher would request "?id=undefined".
    if (!attachment?.id) {
      this.handleImageError();
      return;
    }
    const { currentUser } = UserStore.getState();
    const fetcher = currentUser
      ? AttachmentFetcher.fetchImageAttachment({ id: attachment.id })
      : PublicFetcher.fetchImageAttachment(attachment.id);
    // A failed request rejects, and a try/catch around the call cannot see that
    // - the callback runs long after the block has returned. Handling it here
    // is what puts the placeholder on screen instead of a blank modal.
    fetcher
      .then((result) => {
        if (!result?.data) {
          this.handleImageError();
          return;
        }
        this.replaceFetchSrc(resolvePreview(result, attachment.filename));
      })
      .catch((error) => {
        console.error(`Failed to load image attachment ${attachment.id}:`, error);
        this.handleImageError();
      });
  }

  async fetchImageThumbnail() {
    const { attachment } = this.props;
    const fileType = attachment?.file?.type;
    const isImage = fileType?.startsWith('image/');
    const defaultNoAttachment = '/images/wild_card/no_attachment.svg';
    const defaultUnavailable = '/images/wild_card/not_available.svg';
    if (attachment?.thumb) {
      const { currentUser } = UserStore.getState();
      const src = currentUser
        ? await fetchImageSrcByAttachmentId(attachment.id, attachment.updated_at)
        : await fetchPublicThumbnailSrc(attachment.id, attachment.updated_at);
      this.setState({ thumbnail: src, isPlaceholder: false });
    } else if (attachment?.is_new || attachment?.is_pending) {
      const previewSrc = isImage ? attachment?.file?.preview : defaultUnavailable;
      this.setState({ thumbnail: previewSrc, isPlaceholder: !isImage });
    } else if (attachment?.id || attachment?.filename) {
      this.setState({ thumbnail: filePlaceholderSrc(attachment.filename), isPlaceholder: true });
    } else {
      // An analysis whose files have no thumbnail passes no attachment but
      // hasFiles; "no attachment" would read as if its files were missing.
      const { hasFiles } = this.props;
      this.setState({ thumbnail: hasFiles ? noPreviewImageSrc() : defaultNoAttachment, isPlaceholder: true });
    }
  }

  showPopObject() {
    const { thumbnail } = this.state;
    const { attachment } = this.props;

    return (
      <Tooltip id="popObject" className="large-preview-modal">
        <img src={thumbnail} alt={attachment?.filename} />
      </Tooltip>
    );
  }

  render() {
    const {
      popObject, attachment, placement = 'right'
    } = this.props;
    const {
      isPdf, fetchSrc, thumbnail, isPlaceholder
    } = this.state;

    return (
      <div>
        {/* A placeholder stands for a file the image endpoint cannot show, so
            it neither enlarges on hover nor opens a modal that would only
            report an error. */}
        {isPlaceholder ? (
          <div className="preview-table">
            <img src={thumbnail} alt={attachment?.filename} />
          </div>
        ) : (
          <div
            className="preview-table"
            onClick={this.handleModalShow}
            onKeyPress={this.handleModalShow}
            role="button"
            tabIndex={0}
          >
            <OverlayTrigger
              placement={placement}
              overlay={this.showPopObject()}
            >
              <img
                src={thumbnail}
                alt={attachment?.filename}
              />
            </OverlayTrigger>
          </div>
        )}
        <Modal
          centered
          show={this.state.showModal}
          onHide={this.handleModalClose}
          dialogClassName="noticeModal"
          size="xxxl"
        >
          <Modal.Header closeButton>
            <Modal.Title>{popObject.title}</Modal.Title>
          </Modal.Header>
          <Modal.Body style={{ overflow: 'auto', position: 'relative', minHeight: '400px' }}>
            {isPdf && fetchSrc ? (
              <iframe
                src={fetchSrc}
                width="100%"
                height="600px"
                style={{ border: 'none' }}
                title="PDF Viewer"
              >
                <p>
                  Your browser does not support PDFs.
                  <a href={fetchSrc} target="_blank" rel="noopener noreferrer">
                    Download the PDF
                  </a>
                </p>
              </iframe>
            ) : (
              <img
                src={fetchSrc}
                style={{
                  display: 'block',
                  maxHeight: '80vh',
                  maxWidth: '100%',
                  margin: '0 auto'
                }}
                alt={attachment?.filename}
                onError={this.handleImageError}
              />
            )}
          </Modal.Body>
          <Modal.Footer>
            <Button variant="primary" onClick={this.handleModalClose} className="pull-left">
              Close
            </Button>
          </Modal.Footer>
        </Modal>
      </div>
    );
  }
}

ImageModal.propTypes = {
  attachment: PropTypes.shape({
    id: PropTypes.oneOfType([PropTypes.string, PropTypes.number]),
    filename: PropTypes.string,
    thumb: PropTypes.bool,
    // AttachmentList stamps a Date while an OnlyOffice edit is in progress.
    updated_at: PropTypes.oneOfType([PropTypes.string, PropTypes.instanceOf(Date)]),
    identifier: PropTypes.string,
    is_new: PropTypes.bool,
    is_pending: PropTypes.bool,
    file: PropTypes.shape({
      type: PropTypes.string,
      preview: PropTypes.string,
    })
  }),
  popObject: PropTypes.shape({
    title: PropTypes.string,
  }).isRequired,
  placement: PropTypes.string,
  hasFiles: PropTypes.bool,
};

ImageModal.defaultProps = {
  attachment: undefined,
  placement: 'right',
  hasFiles: false,
};
