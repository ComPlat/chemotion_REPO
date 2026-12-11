import React, { useEffect, useState } from 'react';
import PropTypes from 'prop-types';

export const PER_PAGE_OPTIONS = [10, 20, 50, 100];

// Pagination strip shared by the publication search, review and embargo lists
// so all three read the same: a per-page picker on the left, and
// first / prev / the page number / next / last on the right.
//
// The four step buttons are icon-only, so each one carries its label in
// title + aria-label. The page number between them is an input -- unlabelled,
// since "n of m" flanked by arrows reads as a page on sight -- so a long list
// can be crossed in one jump instead of a run of Next clicks. The whole
// right-hand group is dropped when there is only one page -- there is nothing
// to step through.
const RepoPaginationFooter = ({
  page,
  totalPages,
  perPage,
  onPageChange,
  onPerPageChange,
  loading,
  idPrefix,
  className,
  perPageOptions,
}) => {
  const pages = Math.max(1, totalPages || 1);
  // The input is free text while it is being typed, so it keeps its own draft
  // and only reports a page once it loses focus. Whatever the list actually
  // lands on wins, including a page the parent refused to move to.
  const [draftPage, setDraftPage] = useState(String(page));
  useEffect(() => {
    setDraftPage(String(page));
  }, [page]);

  // Out-of-range numbers clamp rather than revert -- typing past the last page
  // means "the end". Anything unparseable falls back to the current page.
  const commitDraftPage = () => {
    const parsed = parseInt(draftPage, 10);
    const next = Number.isNaN(parsed) ? page : Math.min(pages, Math.max(1, parsed));
    setDraftPage(String(next));
    if (next !== page) onPageChange(next);
  };

  const stepBtn = (target, label, icon, disabled) => (
    <button
      type="button"
      className="btn btn-outline-secondary btn-sm"
      disabled={disabled || loading}
      onClick={() => onPageChange(target)}
      title={label}
      aria-label={label}
    >
      <i className={`fa fa-${icon}`} aria-hidden="true" />
    </button>
  );

  return (
    <div className={`repo-search-footer ${className}`.trim()}>
      <div className="d-flex align-items-center gap-2">
        <label className="small mb-0" htmlFor={`${idPrefix}-per-page`}>
          Show:
        </label>
        <select
          id={`${idPrefix}-per-page`}
          className="form-select form-select-sm"
          style={{ width: 'auto' }}
          value={perPage}
          disabled={loading}
          onChange={(e) => onPerPageChange(parseInt(e.target.value, 10))}
        >
          {perPageOptions.map((n) => (
            <option key={n} value={n}>{n}</option>
          ))}
        </select>
      </div>
      {pages > 1 && (
        <div className="d-flex align-items-center gap-2">
          {stepBtn(1, 'First page', 'angle-double-left', page <= 1)}
          {stepBtn(page - 1, 'Previous page', 'chevron-left', page <= 1)}
          <span className="d-flex align-items-center gap-1 text-nowrap">
            <input
              type="number"
              className="form-control form-control-sm repo-page-input"
              min={1}
              max={pages}
              value={draftPage}
              disabled={loading}
              aria-label={`Page number, 1 to ${pages}`}
              onChange={(e) => setDraftPage(e.target.value)}
              onFocus={(e) => e.target.select()}
              onBlur={commitDraftPage}
              onKeyDown={(e) => {
                // Enter and Escape both hand off to onBlur, so the draft is
                // read in exactly one place -- Escape just resets it first.
                if (e.key === 'Escape') setDraftPage(String(page));
                if (e.key === 'Enter' || e.key === 'Escape') {
                  e.preventDefault();
                  e.target.blur();
                }
              }}
            />
            {`of ${pages}`}
          </span>
          {stepBtn(page + 1, 'Next page', 'chevron-right', page >= pages)}
          {stepBtn(pages, 'Last page', 'angle-double-right', page >= pages)}
        </div>
      )}
    </div>
  );
};

RepoPaginationFooter.propTypes = {
  page: PropTypes.number.isRequired,
  totalPages: PropTypes.number.isRequired,
  perPage: PropTypes.number.isRequired,
  onPageChange: PropTypes.func.isRequired,
  onPerPageChange: PropTypes.func.isRequired,
  loading: PropTypes.bool,
  idPrefix: PropTypes.string.isRequired,
  className: PropTypes.string,
  perPageOptions: PropTypes.arrayOf(PropTypes.number),
};

RepoPaginationFooter.defaultProps = {
  loading: false,
  className: '',
  perPageOptions: PER_PAGE_OPTIONS,
};

export default RepoPaginationFooter;
