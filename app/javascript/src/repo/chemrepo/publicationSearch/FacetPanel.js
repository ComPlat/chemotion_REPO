import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Form } from 'react-bootstrap';
import FacetGroup from 'src/repo/chemrepo/publicationSearch/FacetGroup';
import RepoSearchFetcher from 'src/repo/fetchers/RepoSearchFetcher';
import { MOLECULE_ARCHIVE_TYPE } from 'src/repo/chemrepo/publicationSearch/searchSeed';
import { UserLabel } from 'src/components/UserLabels';

const fetchAuthorSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('author', q, 20).then((res) => (res && res.result) || []);

const fetchContributorSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('contributor', q, 20).then((res) => (res && res.result) || []);

const fetchInstitutionSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('institution', q, 20).then((res) => (res && res.result) || []);

const fetchOntologySuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('ontology', q, 20).then((res) => (res && res.result) || []);

const fetchReactionTypeSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('reaction_type', q, 20).then((res) => (res && res.result) || []);

const fetchEmbargoSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('embargo', q, 20).then((res) => (res && res.result) || []);

const fetchUserLabelSuggestions = (q) =>
  RepoSearchFetcher.fetchFacetValues('user_label', q, 20).then((res) => (res && res.result) || []);

// Labels are drawn as the same coloured chip the review page uses. Every
// option here comes from the backend's public-only label query, so
// access_level is always 2 (global) — a private label never reaches this page.
const renderUserLabel = (opt) => (
  <UserLabel
    title={opt.label || String(opt.value)}
    color={opt.color || '#428bca'}
    access_level={2}
  />
);

// Sample and Reaction are shown as their element_type; Molecule Archive is a
// data type of its own (archive samples) and needs a readable label.
const dataTypeLabel = (value) =>
  value === MOLECULE_ARCHIVE_TYPE ? 'Molecule Archive' : String(value);

const FacetPanel = ({
  facets, filters, schemeOnly, onToggleFilter, onSchemeOnlyChange, onClearAll,
}) => {
  // Expanded by default: the data type is the primary way into the result set.
  const [elementCollapsed, setElementCollapsed] = useState(false);
  const schemeCount = facets.schemeOnly && facets.schemeOnly.count;
  const dataTypeOptions = facets.elementTypes || [];
  // Listed after Scheme-only so the Sample/Reaction choices stay together.
  const archiveOption = dataTypeOptions.find(
    (o) => o.value === MOLECULE_ARCHIVE_TYPE,
  );
  const elementOptions = dataTypeOptions.filter((o) => o !== archiveOption);
  const renderDataTypeOption = (opt) => {
    const id = `repo-search-elementTypes-${opt.value}`;
    const checked = (filters.elementTypes || []).includes(opt.value);
    return (
      <Form.Check
        key={id}
        type="checkbox"
        id={id}
        checked={checked}
        onChange={() => onToggleFilter('elementTypes', opt.value)}
        label={(
          <span>
            {dataTypeLabel(opt.value)}
            {typeof opt.count === 'number' && (
              <>
                {' '}
                <Badge bg="secondary" pill>
                  {opt.count}
                </Badge>
              </>
            )}
          </span>
        )}
      />
    );
  };
  // Year list is small (<30 values) so we filter the already-loaded options
  // client-side instead of round-tripping to the server.
  const fetchYearSuggestions = (q) => {
    const term = String(q).toLowerCase();
    return Promise.resolve(
      (facets.years || []).filter((opt) => String(opt.value).toLowerCase().includes(term))
    );
  };
  return (
    <div className="repo-search-facet-panel">
      <div className="repo-search-section-header">
        <h5 className="repo-search-section-title">Filters</h5>
        <button
          type="button"
          className="btn btn-link btn-sm p-0"
          onClick={onClearAll}
        >
          Clear all
        </button>
      </div>
      <div className="repo-search-facet-group">
        <div className="repo-search-facet-title-row">
          <button
            type="button"
            className="repo-search-facet-title-toggle"
            onClick={() => setElementCollapsed((c) => !c)}
            aria-expanded={!elementCollapsed}
          >
            <i
              className={`fa fa-caret-${elementCollapsed ? 'right' : 'down'} repo-search-facet-caret`}
              aria-hidden="true"
            />
            <span className="repo-search-facet-title">Data type</span>
          </button>
          {(filters.elementTypes || []).map((val) => {
            const label = dataTypeLabel(val);
            return (
              <span key={val} className="repo-search-facet-chip">
                <span className="repo-search-facet-chip-label">{label}</span>
                <button
                  type="button"
                  className="repo-search-facet-chip-remove"
                  onClick={() => onToggleFilter('elementTypes', val)}
                  aria-label={`Remove ${label}`}
                >
                  <i className="fa fa-times" aria-hidden="true" />
                </button>
              </span>
            );
          })}
          {schemeOnly && (
            <span className="repo-search-facet-chip">
              <span className="repo-search-facet-chip-label">Scheme-only</span>
              <button
                type="button"
                className="repo-search-facet-chip-remove"
                onClick={() => onSchemeOnlyChange(null)}
                aria-label="Remove scheme-only filter"
              >
                <i className="fa fa-times" aria-hidden="true" />
              </button>
            </span>
          )}
        </div>
        {!elementCollapsed && (
          <>
            {elementOptions.map(renderDataTypeOption)}
            <Form.Check
              type="checkbox"
              id="repo-search-scheme-only"
              checked={!!schemeOnly}
              onChange={(e) => onSchemeOnlyChange(e.target.checked ? true : null)}
              label={(
                <span>
                  Scheme-only reactions
                  {typeof schemeCount === 'number' && (
                    <>
                      {' '}
                      <Badge bg="secondary" pill>
                        {schemeCount}
                      </Badge>
                    </>
                  )}
                </span>
              )}
            />
            {archiveOption && renderDataTypeOption(archiveOption)}
          </>
        )}
      </div>
      {/* Next to Data type and open like it: embargo bundles are the other
          main way into the result set. */}
      <FacetGroup
        title="Embargoes"
        groupKey="embargoes"
        options={facets.embargoes || []}
        selected={filters.embargoes || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchEmbargoSuggestions}
        searchPlaceholder="Search embargo by name…"
        defaultExpanded
      />
      <FacetGroup
        title="Year"
        groupKey="years"
        options={facets.years || []}
        selected={filters.years || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchYearSuggestions}
        searchPlaceholder="Search year (e.g. 2024)…"
      />
      <FacetGroup
        title="Authors"
        groupKey="authors"
        options={facets.authors || []}
        selected={filters.authors || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchAuthorSuggestions}
        searchPlaceholder="Search authors by name…"
      />
      <FacetGroup
        title="Contributors"
        groupKey="contributors"
        options={facets.contributors || []}
        selected={filters.contributors || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchContributorSuggestions}
        searchPlaceholder="Search contributors by name…"
      />
      <FacetGroup
        title="Reaction types"
        groupKey="reactionTypes"
        options={facets.reactionTypes || []}
        selected={filters.reactionTypes || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchReactionTypeSuggestions}
        searchPlaceholder="Search reaction type by name…"
      />
      <FacetGroup
        title="Analysis ontology terms"
        groupKey="ontologies"
        options={facets.ontologies || []}
        selected={filters.ontologies || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchOntologySuggestions}
        searchPlaceholder="Search analysis term by name…"
      />
      <FacetGroup
        title="Institutions"
        groupKey="institutions"
        options={facets.institutions || []}
        selected={filters.institutions || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchInstitutionSuggestions}
        searchPlaceholder="Search institution by name…"
      />
      <FacetGroup
        title="Labels"
        groupKey="userLabels"
        options={facets.userLabels || []}
        selected={filters.userLabels || []}
        onToggle={onToggleFilter}
        fetchSuggestions={fetchUserLabelSuggestions}
        renderOptionLabel={renderUserLabel}
        searchPlaceholder="Search label by name…"
      />
    </div>
  );
};

FacetPanel.propTypes = {
  facets: PropTypes.shape({
    elementTypes: PropTypes.array,
    years: PropTypes.array,
    authors: PropTypes.array,
    contributors: PropTypes.array,
    institutions: PropTypes.array,
    ontologies: PropTypes.array,
    reactionTypes: PropTypes.array,
    embargoes: PropTypes.array,
    userLabels: PropTypes.array,
    schemeOnly: PropTypes.shape({ count: PropTypes.number }),
  }).isRequired,
  filters: PropTypes.shape({
    elementTypes: PropTypes.array,
    years: PropTypes.array,
    authors: PropTypes.array,
    contributors: PropTypes.array,
    institutions: PropTypes.array,
    ontologies: PropTypes.array,
    reactionTypes: PropTypes.array,
    embargoes: PropTypes.array,
    userLabels: PropTypes.array,
  }).isRequired,
  schemeOnly: PropTypes.bool,
  onToggleFilter: PropTypes.func.isRequired,
  onSchemeOnlyChange: PropTypes.func.isRequired,
  onClearAll: PropTypes.func.isRequired,
};

FacetPanel.defaultProps = {
  schemeOnly: null,
};

export default FacetPanel;
