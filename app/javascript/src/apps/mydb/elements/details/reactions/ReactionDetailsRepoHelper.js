import React from 'react';
import { Alert, Button, Tab } from 'react-bootstrap';
import uuid from 'uuid';
import UIActions from 'src/stores/alt/actions/UIActions';
import LoadingActions from 'src/stores/alt/actions/LoadingActions';
import RepositoryActions from 'src/repo/actions/RepositoryActions';
import FundingReferences from 'src/repo/chemrepo/funding/FundingReferences';
import { permitOn } from 'src/components/common/uis';
import { reactionReviewValidates } from 'src/repo/chemrepo/PublishCommon';

// ReactionDetails re-renders only on a new reaction object; a plain spread would drop its methods.
const withValidates = (reaction, validates) => Object.assign(
  Object.create(Object.getPrototypeOf(reaction)),
  reaction,
  { validates }
);

/**
 * Helper class for Chemotion Repository related functions in ReactionDetails
 */
class ReactionDetailsRepoHelper {
  /**
   * Get validation block for submission alerts
   * @param {Object} reaction - The reaction object
   * @param {Function} handleResetValidation - Callback to reset validation
   * @returns {JSX.Element|null} - Alert component or null
   */
  static getValidationBlock(reaction, handleResetValidation) {
    const validateObjs = reaction.validates && reaction.validates.filter(v => v.value === false);
    if (!validateObjs || validateObjs.length === 0) {
      return null;
    }

    return (
      <Alert variant="danger" style={{ marginBottom: 'unset', padding: '5px', marginTop: '10px' }}>
        <strong>Submission Alert</strong>&nbsp;&nbsp;
        <Button size="sm" variant="danger" onClick={handleResetValidation}>
          Close Alert
        </Button>
        <br />
        {
          validateObjs.map(m => (
            <div key={uuid.v1()}>{m.message}</div>
          ))
        }
      </Alert>
    );
  }

  /**
   * Render Fundings tab
   * @param {Object} reaction - The reaction object
   * @param {number} ind - Tab index
   * @returns {JSX.Element|null} - Tab component or null
   */
  static fundingsTab(reaction, ind) {
    if (!reaction) {
      return null;
    }
    return (
      <Tab
        eventKey={ind}
        title="Fundings & Awards"
        key={`fundings_${reaction.id}_${ind}`}
      >
        <FundingReferences
          elementId={reaction.id}
          elementType="Reaction"
          isNew={reaction.isNew}
          readOnly={reaction.isNew || !permitOn(reaction)}
        />
      </Tab>
    );
  }

  /**
   * Show publish reaction modal
   * @param {Object} context - The component context (this)
   * @param {boolean} show - Whether to show modal
   */
  static showPublishReactionModal(context, show) {
    context.setState({ showPublishReactionModal: show });
    context.forceUpdate();
  }

  /**
   * Handle comment screen
   * @param {Object} context - The component context (this)
   */
  static handleCommentScreen(context) {
    context.setState({ commentScreen: !context.state.commentScreen });
    UIActions.toggleSidebar();
  }

  /**
   * Force publish refresh and close
   * @param {Object} context - The component context (this)
   * @param {Object} reaction - The reaction object
   * @param {boolean} show - Whether to show modal
   */
  static forcePublishRefreshClose(context, reaction, show) {
    context.setState({ reaction, showPublishReactionModal: show });
    context.forceUpdate();
  }

  /**
   * Reset validation
   * @param {Object} context - The component context (this)
   */
  static handleResetValidation(context) {
    const { reaction } = context.state;
    context.setState({ reaction: withValidates(reaction, []) });
  }

  /**
   * Handle modal analyses check
   * @param {Object} context - The component context (this)
   * @param {Object} reaction - The reaction object
   */
  static handleModalAnalysesCheck(context, reaction) {
    context.setState({ reaction });
  }

  /**
   * Unseal reaction
   * @param {Object} context - The component context (this)
   */
  static unseal(context) {
    const { reaction } = context.state;
    reaction.sealed = false;
    // reaction is mutated in place, so bump the version counter to make
    // shouldComponentUpdate see a state change and re-render (unlock the UI).
    context.setState({
      reaction,
      reactionSvgVersion: (context.state.reactionSvgVersion || 0) + 1,
    });
  }

  /**
   * Handle publish reaction modal
   * @param {Object} context - The component context (this)
   * @param {boolean} show - Whether to show modal
   */
  static handlePublishReactionModal(context, show) {
    context.setState({ showPublishReactionModal: show });
  }

  /**
   * Handle validation before publishing
   * @param {Object} context - The component context (this)
   * @param {Object} element - The element to validate
   */
  static handleValidation(context, element) {
    const reaction = element;
    const validates = reactionReviewValidates(reaction);

    if (validates.length > 0) {
      context.setState({ reaction: withValidates(reaction, validates) });
    } else {
      LoadingActions.start();
      RepositoryActions.reviewPublish(element);
    }
  }
}

export default ReactionDetailsRepoHelper;
