import React from 'react';
import { Alert, Button, Tab } from 'react-bootstrap';
import uuid from 'uuid';
import LoadingActions from 'src/stores/alt/actions/LoadingActions';
import ElementActions from 'src/stores/alt/actions/ElementActions';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import ReactionsFetcher from 'src/fetchers/ReactionsFetcher';
import UIActions from 'src/stores/alt/actions/UIActions';
import RepositoryActions from 'src/repo/actions/RepositoryActions';
import FundingReferences from 'src/repo/chemrepo/funding/FundingReferences';
import { permitOn } from 'src/components/common/uis';
import {
  isProductOfReactionVersion, isPublishedWithReaction, reactionReviewValidates, validateMolecule
} from 'src/repo/chemrepo/PublishCommon';

const notifyResubmit = (message, level) => NotificationActions.add({
  title: 'Resubmit the reaction',
  message,
  level,
  dismissible: 'button',
  autoDismiss: 10,
  position: 'tr',
  uid: 'resubmit_product_reaction',
});

/**
 * Helper class for Chemotion Repository related functions in SampleDetails
 */
class SampleDetailsRepoHelper {
  /**
   * Get validation block for submission alerts
   * @param {Object} sample - The sample object
   * @param {Function} handleAssociateClick - Callback to handle associate click
   * @param {Function} handleResetValidation - Callback to reset validation
   * @returns {JSX.Element|null} - Alert component or null
   */
  static getValidationBlock(sample, handleAssociateClick, handleResetValidation) {
    const validateObjs = sample.validates && sample.validates.filter(v => v.value === false);
    if (!validateObjs || validateObjs.length === 0) {
      return null;
    }

    const validateAssociate = sample.validates && sample.validates.filter(v => v.value === false && v.message.includes('associated'));
    if (validateAssociate && validateAssociate.length > 0) {
      return (
        <Alert variant="danger" style={{ marginBottom: 'unset', padding: '5px', marginTop: '10px' }}>
          <strong>Submission Alert</strong>
          <p>
            This sample is associated with a Reaction and can not be published alone.
          </p>
          <Button size="sm" onClick={handleAssociateClick}>
            Go to Reaction&nbsp;<i className="icon-reaction" />
          </Button>
          <span>&nbsp;&nbsp;or&nbsp;&nbsp;</span>
          <Button size="sm" variant="danger" onClick={handleResetValidation}>
            Close Alert
          </Button>
        </Alert>
      );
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
   * @param {Object} sample - The sample object
   * @param {number} ind - Tab index
   * @returns {JSX.Element|null} - Tab component or null
   */
  static fundingsTab(sample, ind) {
    if (!sample) {
      return null;
    }
    return (
      <Tab
        eventKey={ind}
        title="Fundings & Awards"
        key={`fundings_${sample.id}_${ind}`}
      >
        <FundingReferences
          elementId={sample.id}
          elementType="Sample"
          isNew={sample.isNew}
          readOnly={sample.isNew || !permitOn(sample)}
        />
      </Tab>
    );
  }

  /**
   * Show publish sample modal
   * @param {Object} context - The component context (this)
   * @param {boolean} show - Whether to show modal
   */
  static showPublishSampleModal(context, show) {
    const { sample } = context.state;
    if (show && isProductOfReactionVersion(sample)) {
      // submitted with its reaction: point the user there instead of opening the panel
      sample.validates = [{
        name: `sample [${sample.name}]`, value: false, message: `${sample.name} is associated with a Reaction.`
      }];
      context.setState({ sample });
      return;
    }
    context.setState({ showPublishSampleModal: show });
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
   * @param {Object} sample - The sample object
   * @param {boolean} show - Whether to show modal
   */
  static forcePublishRefreshClose(context, sample, show) {
    context.setState({ sample, showPublishSampleModal: show });
    context.forceUpdate();
  }

  /**
   * Reset validation
   * @param {Object} context - The component context (this)
   */
  static handleResetValidation(context) {
    const { sample } = context.state;
    sample.validates = [];
    context.setState({ sample });
  }

  /**
   * Handle associate click
   * @param {Object} context - The component context (this)
   */
  static handleAssociateClick(context) {
    const { sample } = context.state;
    ElementActions.tryFetchReactionById(sample.tag.taggable_data.reaction_id);
    sample.validates = [];
    context.setState({ sample });
  }

  /**
   * Handle repo xvial
   * @param {Object} context - The component context (this)
   * @param {number} elementId - Element ID
   * @param {*} xvial - Xvial data
   */
  static handleRepoXvial(context, elementId, xvial) {
    context.setState({ xvial });
    ElementActions.refreshElements('sample');
  }

  /**
   * Unseal sample
   * @param {Object} context - The component context (this)
   */
  static unseal(context) {
    const { sample } = context.state;
    sample.sealed = false;
    context.setState({ sample });
  }

  /**
   * Handle validation before publishing
   * @param {Object} context - The component context (this)
   * @param {Object} element - The element to validate
   */
  static handleValidation(context, element) {
    let validates = [];
    const sample = element;
    if (isProductOfReactionVersion(sample)) {
      SampleDetailsRepoHelper.resubmitReaction(sample.tag.taggable_data.reaction_id);
      return;
    }
    if (isPublishedWithReaction(sample)) {
      validates.push({
        name: `sample [${sample.name}]`,
        value: false,
        message: `${sample.name} is associated with a Reaction.`
      });
    } else {
      const analyses = sample.analysisArray();
      if (analyses.length < 1) {
        validates.push({
          name: `sample [${sample.name}]`,
          value: false,
          message: 'Analyses data is missing.'
        });
      } else {
        const validatePt = validateMolecule(sample);
        if (validatePt.length > 0) {
          validates = validates.concat(validatePt);
        }
      }
    }
    console.log('**** validates', validates);
    if (validates.length > 0) {
      sample.validates = validates;
      console.log('**** sample', sample);
      context.setState({ sample });
    } else {
      LoadingActions.start();
      RepositoryActions.reviewPublish(element);
    }
  }

  /**
   * Resubmit the reaction a product version belongs to, after the reaction's own checks.
   * Resubmitting the product alone would only go through its reaction anyway.
   * @param {number} reactionId - The reaction the product belongs to
   */
  static resubmitReaction(reactionId) {
    LoadingActions.start();
    ReactionsFetcher.fetchById(reactionId).then((reaction) => {
      const validates = reaction ? reactionReviewValidates(reaction) : [{ message: 'Reaction not found.' }];
      if (validates.length === 0) {
        RepositoryActions.reviewPublish(reaction);
        return;
      }
      LoadingActions.stop();
      // Open the reaction, which is where the problem is fixed; it is already loaded.
      if (reaction) ElementActions.showFetchedElement(reaction);
      const problems = validates.map((v) => v.message).join(' ');
      notifyResubmit(`This product is resubmitted with its reaction. ${problems}`, 'error');
    }).catch((error) => {
      LoadingActions.stop();
      notifyResubmit(`The reaction could not be resubmitted: ${(error && error.message) || error}`, 'error');
    });
  }
}

export default SampleDetailsRepoHelper;
