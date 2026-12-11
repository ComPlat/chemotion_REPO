import React from 'react';
import PropTypes from 'prop-types';
import Aviator from 'aviator';
import { OverlayTrigger, Tooltip } from 'react-bootstrap';
import UIActions from 'src/stores/alt/actions/UIActions';
import UIStore from 'src/stores/alt/stores/UIStore';
import ElementStore from 'src/stores/alt/stores/ElementStore';
import CollectionStore from 'src/stores/alt/stores/CollectionStore';
import CollectionActions from 'src/stores/alt/actions/CollectionActions';
import CollectionsFetcher from 'src/fetchers/CollectionsFetcher';
import UserInfosTooltip from 'src/apps/mydb/collections/UserInfosTooltip';
import ChevronIcon from 'src/components/common/ChevronIcon';
import { collectionShow, scollectionShow } from 'src/utilities/routesUtils';
import CollectionSubtreeFunctions from 'src/apps/mydb/collections/CollectionSubtreeFunctions';


// Chemotion Repository
import { CollectionDesc, CollectionLabel } from 'src/repo/repoHome/RepoCommon';

const labeling = (label) => {
  if (typeof (label) === 'string' && (label.startsWith('Reviewing') || label.startsWith('Element To Review') || label.startsWith('Reviewed'))) {
    const ls = label.split(',');
    if (ls.length >= 3) {
      const sicon = ls[1].substr(1) === '0' ? '' : <i className="icon-sample"> {ls[1].substr(1)} &nbsp; </i>;
      const ricon = ls[2].substr(1) === '0' ? '' : <i className="icon-reaction"> {ls[2].substr(1)} &nbsp;  </i>;
      return label.startsWith('Reviewing') ?
        (
          <div style={{ display: 'inline', color: 'red' }}>
            {ls[0]} &nbsp; {sicon} {ricon}
          </div>
        ) :
        (
          <div style={{ display: 'inline' }}>
            {ls[0]} &nbsp; {sicon} {ricon}
          </div>
        );
    }
  }
  return label;
}

export default class CollectionSubtree extends React.Component {
  constructor(props) {
    super(props);

    this.state = {
      selected: false,
      visible: false,
      lazyChildren: null
    };

    this.onChange = this.onChange.bind(this);
    this.toggleExpansion = this.toggleExpansion.bind(this);
    this.handleClick = this.handleClick.bind(this);
    this.handleTakeOwnership = this.handleTakeOwnership.bind(this);
  }

  componentDidMount() {
    this.onChange(UIStore.getState());
    UIStore.listen(this.onChange);
  }

  componentDidUpdate(prevProps, prevState) {
    if (this.state.visible && !prevState.visible) this.fetchChildren();
  }

  componentWillUnmount() {
    UIStore.unlisten(this.onChange);
  }

  handleTakeOwnership() {
    const { root: { sharer, id } } = this.props;
    const isSync = !!sharer;
    CollectionActions.takeOwnership({ id, isSync });
  }

  handleClick() {
    const { root } = this.props;
    const { visible } = this.state;
    const uiState = UIStore.getState();
    if (uiState.showCollectionManagement) {
      UIActions.toggleCollectionManagement();
    }
    this.setState({ visible: visible || this.isVisible(root, uiState) });

    const url = (root.sharer)
      ? `/scollection/${root.id}/${this.urlForCurrentElement()}`
      : `/collection/${root.id}/${this.urlForCurrentElement()}`;
    Aviator.navigate(url, { silent: true });

    const collShow = root.sharer ? scollectionShow : collectionShow;
    collShow({ params: { collectionID: root.id } });
  }

  onChange(state) {
    const { root } = this.props;

    if (state.currentCollection) {
      const visible = this.isVisible(root, state);
      const selectedCol = (
        state.currentCollection.id === root.id
        && (
          state.currentCollection.is_synchronized === root.is_synchronized
          || state.currentCollection.isRemote === root.isRemote
        )
      );

      this.setState({
        selected: selectedCol,
        visible
      });
    }
  }

  isVisible(node, uiState) {
    if (node.descendant_ids) {
      const currentCollectionId = parseInt(uiState.currentCollection.id);
      if (node.descendant_ids.indexOf(currentCollectionId) > -1) return true;
    }

    const { visibleRootsIds } = CollectionStore.getState();
    return (visibleRootsIds.indexOf(node.id) > -1);
  }

  canTakeOwnership() {
    const { root, isRemote } = this.props;
    const isTakeOwnershipAllowed = root.permission_level === 5;
    const isSync = !!((root.sharer && root.user && root.user.type !== 'Group'));
    return (isRemote || isSync) && isTakeOwnershipAllowed;
  }

  urlForCurrentElement() {
    const { currentElement } = ElementStore.getState();

    if (Array.isArray(currentElement) && currentElement.length > 0) {
    // When currentElement is an array, use the first item (special handling for vessel templates)
      const template = currentElement[0];
      return template.isNew
        ? `${template.type}/new`
        : `${template.type}/${template.id}`;
    } if (currentElement) {
      return currentElement.isNew
        ? `${currentElement.type}/new`
        : `${currentElement.type}/${currentElement.id}`;
    }

    return '';
  }

  fetchChildren() {
    const { root } = this.props;
    if (root.children || this.state.lazyChildren || this.fetching || !root.children_count) return;

    this.fetching = true;
    CollectionsFetcher.fetchChildren(root.id)
      .then((lazyChildren) => this.setState({ lazyChildren }))
      .catch(() => { this.fetching = false; });
  }

  childNodes() {
    const { root } = this.props;
    return root.children || this.state.lazyChildren || [];
  }

  toggleExpansion(e) {
    e.stopPropagation();
    const { root } = this.props;
    let { visible } = this.state;
    visible = !visible;
    this.setState({ visible });

    let { visibleRootsIds } = CollectionStore.getState();
    if (visible) {
      visibleRootsIds.push(root.id);
    } else {
      const descendantIds = root.descendant_ids
        ? root.descendant_ids
        : this.childNodes().map((s) => s.id);
      descendantIds.push(root.id);
      visibleRootsIds = visibleRootsIds.filter((x) => descendantIds.indexOf(x) === -1);
    }

    // Remove duplicate
    const newIds = Array.from(new Set(visibleRootsIds));
    CollectionActions.updateCollectrionTree(newIds);
  }

  render() {
    const { root, isRemote, level } = this.props;
    const { visible, selected } = this.state;
    const sharedUsers = root.sync_collections_users;
    const children = this.childNodes();

    return (
      <div key={root.id}>
        <div
          id={`tree-id-${root.label}`}
          className={`tree-view__item ${selected ? 'tree-view__item--selected' : ''}`}
          onClick={this.handleClick}
          style={{ paddingLeft: `${(level - 0.5) * 12}px` }}
        >
          {children.length > 0 || root.children_count > 0 ? (
            <ChevronIcon
              direction={visible ? 'down' : 'right'}
              onClick={this.toggleExpansion}
            />
          )
            : (<i className="fa fa-fw" />)}
          <CollectionLabel label={root.label} />
          <CollectionDesc label={root.label} />
          {root.inventory_prefix && (
            <OverlayTrigger
              placement="top"
              overlay={<Tooltip id="collection_inventory_label">{root.inventory_prefix}</Tooltip>}
            >
              <i className="fa fa-tag" />
            </OverlayTrigger>
          )}
          {this.canTakeOwnership() && (
            <i
              className="fa fa-exchange"
              onClick={this.handleTakeOwnership}
            />
          )}
          {(sharedUsers && sharedUsers.length > 0) && (
            <OverlayTrigger placement="top" overlay={<UserInfosTooltip users={sharedUsers} />}>
              <i className="fa fa-share-alt" />
            </OverlayTrigger>
          )}
          {/* <CollectionSubtreeFunctions collectionId={root.id} /> Comment out, tag: R*/}
        </div>
        {visible && (
          <div className="tree-view">
            {children.map((child) => (
              <CollectionSubtree key={child.id} root={child} isRemote={isRemote} level={level + 1} />
            ))}
          </div>
        )}
      </div>
    );
  }
}

CollectionSubtree.propTypes = {
  isRemote: PropTypes.bool,
  root: PropTypes.object,
  level: PropTypes.number
};
