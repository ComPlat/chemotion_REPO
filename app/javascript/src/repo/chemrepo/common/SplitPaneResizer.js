import React from 'react';

// Both panes stay usable no matter where the divider is dropped.
const MIN_LIST = 260;
const MIN_DETAIL = 360;
// Arrow-key nudge, in px.
const KEY_STEP = 24;

export const DEFAULT_LIST_WIDTH = 420;

// Drag-to-resize for a two-pane split view (list on the left, detail on the
// right), shared by the publication, molecule archive, review and embargo pages.
//
// The host component keeps `listWidth` (px) in its state and spreads
// `listStyle()` onto the list column while the split is open; the detail column
// flex-grows into what is left. Document-level listeners keep the drag tracking
// even when the pointer leaves the thin handle.
export default class SplitPaneResizer {
  constructor(host, { minList = MIN_LIST, minDetail = MIN_DETAIL } = {}) {
    this.host = host;
    this.minList = minList;
    this.minDetail = minDetail;
    this.listRef = React.createRef();
    this.container = null;
    this.pendingWidth = null;
    this.start = this.start.bind(this);
    this.onMove = this.onMove.bind(this);
    this.stop = this.stop.bind(this);
    this.onKeyDown = this.onKeyDown.bind(this);
  }

  onMove(e) {
    const el = this.listRef.current;
    if (!this.container || !el) return;
    const rect = this.container.getBoundingClientRect();
    const max = Math.max(this.minList, rect.width - this.minDetail);
    const width = Math.min(max, Math.max(this.minList, e.clientX - rect.left));
    // Mutate the list style directly during the drag so the heavy detail pane
    // isn't re-rendered on every mousemove; commit to state on mouseup.
    this.pendingWidth = width;
    el.style.flex = `0 0 ${width}px`;
    el.style.width = `${width}px`;
  }

  // The divider is a focusable separator, so arrow keys nudge the split by a
  // fixed step (clamped to the same bounds as the drag).
  onKeyDown(e) {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
    e.preventDefault();
    const rect = e.currentTarget.parentNode.getBoundingClientRect();
    const max = Math.max(this.minList, rect.width - this.minDetail);
    const step = e.key === 'ArrowLeft' ? -KEY_STEP : KEY_STEP;
    this.host.setState((s) => ({
      listWidth: Math.min(max, Math.max(this.minList, s.listWidth + step)),
    }));
  }

  start(e) {
    e.preventDefault();
    this.container = e.currentTarget.parentNode;
    document.addEventListener('mousemove', this.onMove);
    document.addEventListener('mouseup', this.stop);
    document.body.style.userSelect = 'none';
    document.body.style.cursor = 'col-resize';
  }

  // Also called from componentWillUnmount, so it must be safe with no drag
  // in flight.
  stop() {
    document.removeEventListener('mousemove', this.onMove);
    document.removeEventListener('mouseup', this.stop);
    document.body.style.userSelect = '';
    document.body.style.cursor = '';
    if (this.pendingWidth != null) {
      this.host.setState({ listWidth: this.pendingWidth });
      this.pendingWidth = null;
    }
  }

  // Inline width for the list column; `undefined` outside the split so the
  // column falls back to its full-width layout.
  listStyle(isSplit) {
    if (!isSplit) return undefined;
    const { listWidth } = this.host.state;
    return { flex: `0 0 ${listWidth}px`, width: `${listWidth}px` };
  }

  // Everything the divider element needs; each page brings its own class name.
  // A focusable separator must report its position, so the list width (px) is
  // exposed as the value, bounded like the drag. Before the first render the
  // container width is unknown and the current width stands in as the maximum.
  handleProps(className) {
    const { listWidth } = this.host.state;
    const container = this.listRef.current?.parentNode;
    const max = container
      ? Math.max(this.minList, container.getBoundingClientRect().width - this.minDetail)
      : Math.max(this.minList, listWidth);
    return {
      className,
      role: 'separator',
      'aria-orientation': 'vertical',
      'aria-label': 'Resize list and detail',
      'aria-valuenow': Math.round(Math.min(max, Math.max(this.minList, listWidth))),
      'aria-valuemin': this.minList,
      'aria-valuemax': Math.round(max),
      'aria-valuetext': `List width ${Math.round(listWidth)} pixels`,
      tabIndex: 0,
      title: 'Drag to resize',
      onMouseDown: this.start,
      onKeyDown: this.onKeyDown,
    };
  }
}
