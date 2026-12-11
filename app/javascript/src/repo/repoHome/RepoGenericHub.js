import React, { useEffect, useState, useMemo, useCallback } from 'react';
import PropTypes from 'prop-types';
import { Button, Col, Row } from 'react-bootstrap';
import { GenGridBase } from 'chem-generic-ui-viewer';
import GenericBaseFetcher from 'src/fetchers/GenericBaseFetcher';
import LabimotionDoiFetcher from 'src/fetchers/LabimotionDoiFetcher';
import Utils from 'src/utilities/Functions';
import RepoGenericHubDesc from 'src/repo/repoHome/RepoGenericHubDesc';
import { capitalizeFirstLetter } from 'src/repo/chemrepo/format-utils';
import RepoGenericTemplateModal from 'src/repo/repoHome/RepoGenericTemplateModal';
import RepoGenericDoiModal from 'src/repo/repoHome/RepoGenericDoiModal';
import RepoGenericTemplateFinder from 'src/repo/repoHome/RepoGenericTemplateFinder';
import RepoGenericTemplateComment from 'src/repo/repoHome/RepoGenericTemplateComment';
import ContactEmail from 'src/repo/chemrepo/core/ContactEmail';

// Reusable styles
const styles = {
  menuContainer: collapsed => ({
    padding: collapsed ? '10px 5px' : '10px',
    borderRadius: '5px',
    marginBottom: '15px',
    minHeight: '400px',
    transition: 'all 0.3s ease',
  }),
  menuToggle: {
    background: 'none',
    border: 'none',
    color: '#333',
    fontSize: '16px',
  },
  menuButton: {
    width: '100%',
  },
  collapsedButton: {
    width: '40px',
    height: '40px',
    padding: '8px',
  },
  headerContainer: {
    width: '100%',
    display: 'flex',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  gridContainer: {
    width: '100%',
  },
  welcomeContainer: {
    textAlign: 'center',
    padding: '50px',
    color: '#666',
  },
  menuButtonContainer: {
    display: 'flex',
    flexDirection: 'column',
    gap: '10px',
  },
  collapsedButtonContainer: {
    display: 'flex',
    flexDirection: 'column',
    gap: '15px',
    alignItems: 'center',
  },
};

// Menu configuration
const MENU_ITEMS = [
  {
    id: 'templates',
    label: 'LabIMotion Template Hub',
    icon: 'fa-home',
    title: 'Welcome to the LabIMotion Template Hub',
  },
  {
    id: 'element',
    label: 'Generic Element Templates',
    icon: 'fa-cube',
    title: 'Generic Element Templates',
  },
  {
    id: 'segment',
    label: 'Generic Segment Templates',
    icon: 'fa-puzzle-piece',
    title: 'Generic Segment Templates',
  },
  {
    id: 'dataset',
    label: 'Generic Dataset Templates',
    icon: 'fa-database',
    title: 'Generic Dataset Templates',
  },
  {
    id: 'finder',
    label: 'Find a Template',
    icon: 'fa-search',
    title: 'Find a specific template by type, name and release version',
  },
];

// Menu ids whose right-hand content is the templates grid (vs. a custom page).
const GRID_TYPES = ['element', 'segment', 'dataset'];

const getCurrentDateTimeString = () => {
  const now = new Date();
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, '0');
  const day = String(now.getDate()).padStart(2, '0');
  const hours = String(now.getHours()).padStart(2, '0');
  const minutes = String(now.getMinutes()).padStart(2, '0');
  const seconds = String(now.getSeconds()).padStart(2, '0');

  return `${year}-${month}-${day}_${hours}-${minutes}-${seconds}`;
};

const downloadFile = (data, filename) => {
  const href = `data:text/json;charset=utf-8,${encodeURIComponent(
    JSON.stringify(data, null, 2)
  )}`;
  Utils.downloadFile({
    contents: href,
    name: `${filename}_${getCurrentDateTimeString()}.json`,
  });
};

// Helper to copy text to clipboard with visual feedback
const copyToClipboardWithFeedback = (text, event, successMessage = 'Copied!') => {
  event.stopPropagation();
  navigator.clipboard
    .writeText(text)
    .then(() => {
      const originalTitle = event.currentTarget.title;
      event.currentTarget.title = successMessage;
      setTimeout(() => {
        event.currentTarget.title = originalTitle;
      }, 2000);
    })
    .catch(err => {
      console.error('Failed to copy to clipboard:', err);
    });
};

// Helper to find record by ID
const findRecordById = (data, id) => {
  return data.find(
    item =>
      (item.identifier && item.identifier === id) ||
      (item.uuid && item.uuid.toString() === id)
  );
};

// Helper to get record ID
const getRecordId = nodeData => nodeData.identifier || nodeData.uuid;

// Index released DOIs by their template's record id (identifier || uuid) so
// they can be merged into the matching grid rows.
const buildDoiMap = (releasedDois) => {
  const map = {};
  (releasedDois || []).forEach((d) => {
    if (d && d.record_id != null) map[d.record_id.toString()] = d;
  });
  return map;
};

// Attaches the released DOI payload (if any) to each template row as `doiInfo`.
const mergeDoiInfo = (data, doiMap) =>
  data.map((item) => {
    const key = getRecordId(item);
    return { ...item, doiInfo: (key != null && doiMap[key.toString()]) || null };
  });

const TemplateRenderer = params => {
  const { node, downloadName, templateType } = params;
  const onShow = () => {
    node.setSelected(true, true);
    downloadFile(
      node.data.properties_release || {},
      `${downloadName}_${node.data.label || ''}_${node.data.identifier || ''}`
    );
  };

  return (
    <span>
      <RepoGenericTemplateModal element={node.data} name={node.data.label} />
      &nbsp;
      <Button onClick={onShow} title="Download Template" size="sm">
        <i className="fa fa-download" aria-hidden="true" />
      </Button>
      &nbsp;
      <RepoGenericTemplateComment
        type={templateType}
        identifier={getRecordId(node.data)?.toString()}
        name={node.data.label}
      />
    </span>
  );
};

// Renders the released DOI for a template (resolver link + a metadata modal),
// or an em dash when the template has no released DOI.
const DoiRenderer = params => {
  const { node } = params;
  const info = node.data?.doiInfo;
  if (!info || !info.doi) {
    return <span className="text-muted">—</span>;
  }

  // Buttons render first and never shrink so they stay visible; the DOI link
  // truncates with an ellipsis (full value in its tooltip) when the cell is
  // too narrow. Otherwise ag-grid clips the cell and hides the buttons.
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: '4px', minWidth: 0 }}>
      <RepoGenericDoiModal info={info} name={node.data.label} />
      <Button
        onClick={e => copyToClipboardWithFeedback(info.doi, e, 'DOI copied!')}
        title="Copy DOI"
        size="sm"
        style={{ flex: '0 0 auto' }}
      >
        <i className="fa fa-clipboard" aria-hidden="true" />
      </Button>
      <a
        href={info.doi_url}
        target="_blank"
        rel="noopener noreferrer"
        title={`Resolve DOI: ${info.doi}`}
        style={{
          overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', minWidth: 0,
        }}
      >
        <i className="fa fa-external-link" aria-hidden="true" />
        &nbsp;{info.doi}
      </a>
    </div>
  );
};

// Formats published author entries (camelCase keys, as stored by the DOI
// publication editor) into display names.
const formatAuthorNames = authors =>
  (authors || [])
    .map(a => `${a.givenName || a.given_name || ''} ${a.familyName || a.family_name || ''}`.trim())
    .filter(Boolean);

// Renders the published authors of a template's released DOI, or an em dash when
// the template has no released DOI / no authors.
const AuthorsRenderer = params => {
  const { node } = params;
  const info = node.data?.doiInfo;
  const authors = info && info.publication ? formatAuthorNames(info.publication.authors) : [];
  if (!authors.length) {
    return <span className="text-muted">—</span>;
  }

  const text = authors.join(', ');
  return <span title={text}>{text}</span>;
};

const LinkRenderer = params => {
  const { node, menuSelected } = params;
  const recordId = getRecordId(node.data);
  const shareableLink = `${window.location.origin}${window.location.pathname}?type=${menuSelected}&id=${recordId}`;

  return (
    <Button
      onClick={e => copyToClipboardWithFeedback(shareableLink, e, 'Copied!')}
      title="Copy direct link"
      bsSize="small"
    >
      <i className="fa fa-link" aria-hidden="true" />
    </Button>
  );
};

const DownloadLinkRenderer = params => {
  const { node, menuSelected } = params;
  const recordId = getRecordId(node.data);
  const downloadLink = `${window.location.origin}${window.location.pathname}?type=${menuSelected}&id=${recordId}&download=true`;

  return (
    <Button
      onClick={e => copyToClipboardWithFeedback(downloadLink, e, 'Download link copied!')}
      title="Copy download link"
      bsSize="small"
    >
      <i className="fa fa-download" aria-hidden="true" />
      <i className="fa fa-link" aria-hidden="true" style={{ marginLeft: '2px' }} />
    </Button>
  );
};

const BelongsToRenderer = params => {
  const { data } = params;
  return (
    <>
      {data.element_klass?.label}
      &nbsp;
      <i className={data.element_klass?.icon_name} aria-hidden="true" />
    </>
  );
};

const IconRenderer = params => {
  const { value, iconStyle } = params;
  return (
    <i
      className={value}
      aria-hidden="true"
      style={iconStyle || { color: 'black' }}
    />
  );
};

// Common column configurations
const COMMON_COLUMNS = {
  version: { headerName: 'Version', width: 80, minWidth: 80, field: 'version' },
  releasedAt: { headerName: 'Released at', field: 'released_at' },
  doi: {
    headerName: 'DOI',
    field: 'doiInfo.doi',
    minWidth: 320,
    cellRenderer: DoiRenderer,
    sortable: false,
    filter: false,
  },
  authors: {
    headerName: 'Authors',
    field: 'doiInfo.publication.authors',
    minWidth: 180,
    cellRenderer: AuthorsRenderer,
    sortable: false,
    filter: false,
  },
  uuid: { headerName: 'Id', field: 'uuid', hide: true },
  identifier: { headerName: 'Identifier', field: 'identifier', hide: true },
  link: menuSelected => ({
    headerName: 'Link',
    width: 80,
    minWidth: 80,
    cellRenderer: LinkRenderer,
    cellRendererParams: { menuSelected },
    sortable: false,
    filter: false,
  }),
  downloadLink: menuSelected => ({
    headerName: 'DL Link',
    width: 80,
    minWidth: 80,
    cellRenderer: DownloadLinkRenderer,
    cellRendererParams: { menuSelected },
    sortable: false,
    filter: false,
  }),
  template: menuSelected => ({
    headerName: 'Template',
    // Fits View Example + download + comment, so the comment button is not cut off.
    minWidth: 210,
    cellRenderer: TemplateRenderer,
    cellRendererParams: {
      downloadName: `Generic ${capitalizeFirstLetter(menuSelected)} Template`,
      templateType: menuSelected,
    },
    sortable: false,
    filter: false,
  }),
};

// Create column definitions
const createColumnDefs = menuSelected => ({
  element: [
    { field: 'name', minWidth: 170 },
    { headerName: 'Prefix', width: 80, minWidth: 80, field: 'klass_prefix' },
    { headerName: 'Element label', field: 'label' },
    {
      headerName: 'Icon',
      field: 'icon_name',
      minWidth: 80,
      width: 80,
      sortable: false,
      filter: false,
      cellRenderer: IconRenderer,
    },
    { headerName: 'Description', field: 'desc' },
    COMMON_COLUMNS.version,
    COMMON_COLUMNS.releasedAt,
    COMMON_COLUMNS.doi,
    COMMON_COLUMNS.authors,
    COMMON_COLUMNS.uuid,
    COMMON_COLUMNS.identifier,
    COMMON_COLUMNS.template(menuSelected),
  ],
  segment: [
    { headerName: 'Segment label', field: 'label' },
    { headerName: 'Description', field: 'desc' },
    {
      headerName: 'Belongs to',
      field: 'element_klass.name',
      minWidth: 80,
      cellRenderer: BelongsToRenderer,
    },
    COMMON_COLUMNS.version,
    COMMON_COLUMNS.releasedAt,
    COMMON_COLUMNS.doi,
    COMMON_COLUMNS.authors,
    COMMON_COLUMNS.uuid,
    COMMON_COLUMNS.identifier,
    COMMON_COLUMNS.template(menuSelected),
  ],
  dataset: [
    {
      hide: true,
      headerName: '#',
      valueFormatter: params => `${parseInt(params.node.id, 10) + 1}`,
      sortable: false,
    },
    {
      headerName: 'Chemical Methods Ontology',
      field: 'label',
      minWidth: 350,
    },
    COMMON_COLUMNS.version,
    COMMON_COLUMNS.releasedAt,
    COMMON_COLUMNS.doi,
    COMMON_COLUMNS.authors,
    COMMON_COLUMNS.uuid,
    COMMON_COLUMNS.identifier,
    COMMON_COLUMNS.template(menuSelected),
  ],
});

// Reusable Menu Button Component
const MenuButton = ({ item, isSelected, isCollapsed, onClick }) => {
  if (isCollapsed) {
    return (
      <Button
        variant={isSelected ? 'primary' : 'default'}
        style={styles.collapsedButton}
        onClick={e => onClick(e, item.id)}
        title={item.title}
      >
        <i className={`fa ${item.icon}`} aria-hidden="true" />
      </Button>
    );
  }

  return (
    <Button
      variant={isSelected ? 'primary' : 'default'}
      className="text-start"
      style={styles.menuButton}
      onClick={e => onClick(e, item.id)}
      title={item.title}
    >
      <i className={`fa ${item.icon}`} aria-hidden="true" />
      &nbsp;{item.label}
    </Button>
  );
};

MenuButton.propTypes = {
  item: PropTypes.shape({
    id: PropTypes.string.isRequired,
    label: PropTypes.string.isRequired,
    icon: PropTypes.string.isRequired,
    title: PropTypes.string.isRequired,
  }).isRequired,
  isSelected: PropTypes.bool.isRequired,
  isCollapsed: PropTypes.bool.isRequired,
  onClick: PropTypes.func.isRequired,
};

// Header component for grid views
const GridHeader = ({ menuSelected }) => (
  <div style={styles.headerContainer}>
    <h3 style={{ marginBottom: '20px' }}>
      {`Generic ${capitalizeFirstLetter(menuSelected)} Templates`}
    </h3>
    <div style={{ position: 'relative' }}>
      <span className="contact" style={{ marginLeft: '10px' }}>
        <ContactEmail
          email="chemotion-labimotion@lists.kit.edu"
          label="Send feedback about LabIMotion"
          size="sm"
        />
      </span>
      <span className="contact">
        <Button
          onClick={() => {
            window.open('https://www.chemotion.net/docs/labimotion', '_blank');
          }}
          size="sm"
        >
          <i className="fa fa-book" aria-hidden="true" />
          &nbsp;LabIMotion Docs
        </Button>
      </span>
    </div>
  </div>
);

GridHeader.propTypes = {
  menuSelected: PropTypes.string.isRequired,
};

const RepoGenericHub = () => {
  const [state, setState] = useState({
    menuSelected: 'templates',
    gridData: [],
    menuCollapsed: false,
  });

  const { menuSelected, gridData, menuCollapsed } = state;

  // Helper function to update browser URL
  const updateBrowserUrl = useCallback((type, id = null) => {
    if (type === 'templates') {
      window.history.pushState({}, '', window.location.pathname);
    } else {
      const newUrl = id
        ? `${window.location.pathname}?type=${type}&id=${id}`
        : `${window.location.pathname}?type=${type}`;
      window.history.pushState({}, '', newUrl);
    }
  }, []);

  // Helper function to highlight a row in the grid
  const highlightRow = useCallback((data, targetId) => {
    if (!targetId || !data.length) return;

    setTimeout(() => {
      const targetIndex = data.findIndex(item => {
        const itemId = getRecordId(item);
        return itemId === targetId || itemId?.toString() === targetId;
      });

      if (targetIndex !== -1) {
        const rows = document.querySelectorAll('.ag-row');
        if (rows[targetIndex]) {
          rows[targetIndex].style.backgroundColor = '#e3f2fd';
          rows[targetIndex].style.fontWeight = 'bold';
          rows[targetIndex].scrollIntoView({
            behavior: 'smooth',
            block: 'center',
          });
        }
      }
    }, 300);
  }, []);

  // Helper function to download template by ID
  const downloadTemplateById = useCallback((type, id) => {
    GenericBaseFetcher.open(
      `list?klass=${capitalizeFirstLetter(type)}Klass&with_props=true`,
      'GET'
    )
      .then(result => {
        const data = result?.list || [];
        const targetRecord = findRecordById(data, id);

        if (targetRecord) {
          const filename = `Generic_${capitalizeFirstLetter(type)}_Template_${targetRecord.label || ''}_${id}`;
          downloadFile(targetRecord.properties_release || {}, filename);
        }
      })
      .catch(error => {
        console.error('Error downloading template:', error);
      });
  }, []);

  // Shared function to fetch data by type
  const fetchDataByType = useCallback(
    (type, highlightId = null) => {
      // 'templates' (welcome) and 'finder' are custom pages, not grids.
      if (!GRID_TYPES.includes(type)) {
        setState(prevState => ({
          ...prevState,
          menuSelected: type,
          gridData: [],
        }));
        updateBrowserUrl(type);
        return;
      }

      Promise.all([
        GenericBaseFetcher.open(
          `list?klass=${capitalizeFirstLetter(type)}Klass&with_props=true`,
          'GET'
        ),
        // Released DOIs are a best-effort enrichment; never block the list on them.
        LabimotionDoiFetcher.fetchReleasedDois(type).catch(() => []),
      ])
        .then(([result, releasedDois]) => {
          const data = mergeDoiInfo(result?.list || [], buildDoiMap(releasedDois));
          setState(prevState => ({
            ...prevState,
            menuSelected: type,
            gridData: data,
          }));

          updateBrowserUrl(type, highlightId);

          if (highlightId) {
            highlightRow(data, highlightId);
          }
        })
        .catch(error => {
          console.error(`Error fetching ${type} data:`, error);
          setState(prevState => ({
            ...prevState,
            menuSelected: type,
            gridData: [],
          }));
        });
    },
    [updateBrowserUrl, highlightRow]
  );

  // Handle URL parameters on component mount
  useEffect(() => {
    const urlParams = new URLSearchParams(window.location.search);
    const type = urlParams.get('type');
    const id = urlParams.get('id');
    const shouldDownload = urlParams.get('download') === 'true';

    if (type === 'finder') {
      // Switch to the Finder tab WITHOUT rewriting the URL, so the deep-link
      // params (kind/id/version) survive for RepoGenericTemplateFinder to read
      // on mount. (fetchDataByType would normalise the URL to ?type=finder.)
      setState(prevState => ({ ...prevState, menuSelected: 'finder', gridData: [] }));
    } else if (type && GRID_TYPES.includes(type)) {
      fetchDataByType(type, id);

      // If download parameter is present, trigger download after data is loaded
      if (shouldDownload && id) {
        setTimeout(() => downloadTemplateById(type, id), 500);
      }
    }
  }, [fetchDataByType, downloadTemplateById]);

  const toggleMenu = useCallback(e => {
    e.stopPropagation();
    setState(prevState => ({
      ...prevState,
      menuCollapsed: !prevState.menuCollapsed,
    }));
  }, []);

  const clickMenu = useCallback(
    (e, type) => {
      e.stopPropagation();
      fetchDataByType(type);
    },
    [fetchDataByType]
  );

  // Memoize column definitions to prevent unnecessary recalculations
  const columnDefs = useMemo(
    () => createColumnDefs(menuSelected),
    [menuSelected]
  );

  return (
    <Row className="repo-welcome">
      <Col lg={12} md={12} sm={12}>
        <div>
          <Row>
            {/* Left Menu */}
            <Col
              lg={menuCollapsed ? 1 : 2}
              md={menuCollapsed ? 1 : 3}
              sm={12}
              style={{ transition: 'all 0.3s ease' }}
            >
              <div
                className="generic-hub-menu"
                style={styles.menuContainer(menuCollapsed)}
              >
                {/* Menu Toggle Button */}
                <div
                  style={{
                    textAlign: menuCollapsed ? 'center' : 'right',
                    marginBottom: '15px',
                  }}
                >
                  <Button
                    size="sm"
                    onClick={toggleMenu}
                    style={styles.menuToggle}
                    aria-label={menuCollapsed ? 'Expand menu' : 'Collapse menu'}
                  >
                    <i
                      className={`fa ${
                        menuCollapsed ? 'fa-chevron-right' : 'fa-chevron-left'
                      }`}
                    />
                  </Button>
                </div>

                {/* Menu Items */}
                <div
                  style={
                    menuCollapsed
                      ? styles.collapsedButtonContainer
                      : styles.menuButtonContainer
                  }
                >
                  {MENU_ITEMS.map(item => (
                    <MenuButton
                      key={item.id}
                      item={item}
                      isSelected={menuSelected === item.id}
                      isCollapsed={menuCollapsed}
                      onClick={clickMenu}
                    />
                  ))}
                </div>
              </div>
            </Col>

            {/* Right Content */}
            <Col
              lg={menuCollapsed ? 11 : 10}
              md={menuCollapsed ? 11 : 9}
              sm={12}
              style={{ transition: 'all 0.3s ease' }}
            >
              <div className="repo-generic-hub-desc">
                {menuSelected === 'templates' && <RepoGenericHubDesc />}

                {menuSelected === 'finder' && <RepoGenericTemplateFinder />}

                {GRID_TYPES.includes(menuSelected) && (
                  <div style={{ width: '100%', overflow: 'hidden' }}>
                    <GridHeader menuSelected={menuSelected} />
                    <div style={styles.gridContainer}>
                      <GenGridBase
                        columnDefs={columnDefs[menuSelected]}
                        rowData={gridData}
                        height="60vh"
                      />
                    </div>
                  </div>
                )}

                {!menuSelected && (
                  <div style={styles.welcomeContainer}>
                    <h4>Welcome to Generic Templates Hub</h4>
                    <p>
                      Please select a template type from the menu on the left to
                      view available templates.
                    </p>
                  </div>
                )}
              </div>
            </Col>
          </Row>
        </div>
      </Col>
    </Row>
  );
};

export default RepoGenericHub;
