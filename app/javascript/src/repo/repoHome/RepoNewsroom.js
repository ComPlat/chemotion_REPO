import React, { Component, useState } from 'react';
import PropTypes from 'prop-types';
import { Container, Button } from 'react-bootstrap';
import { orderBy, slice, groupBy } from 'lodash';
import moment from 'moment';
import PublicActions from 'src/repo/actions/PublicActions';
import PublicStore from 'src/repo/stores/PublicStore';
import ArticleFetcher from 'src/repo/fetchers/ArticleFetcher';
import { DateFormatYMDLong } from 'src/repo/repoHome/RepoCommon';
import BackSoonPage from 'src/repo/chemrepo/BackSoonPage';

const PAGE_SIZE = 6;

const articleShape = PropTypes.shape({
  key: PropTypes.string,
  title: PropTypes.string,
  firstParagraph: PropTypes.string,
  cover_image: PropTypes.string,
  creator_name: PropTypes.string,
  published_at: PropTypes.string,
  created_at: PropTypes.string,
});

// Articles without a cover (or with one that 404s) render text-only rather than
// a broken image; the caller drops the media box when this returns null.
const Cover = ({ article, className }) => {
  const [broken, setBroken] = useState(false);
  if (!article.cover_image || broken) return null;
  return (
    <div className={className}>
      <img
        src={`/newsroom/${article.cover_image}`}
        alt=""
        loading="lazy"
        onError={() => setBroken(true)}
      />
    </div>
  );
};

const articleDate = article => (
  DateFormatYMDLong(article.published_at ? article.published_at : article.created_at)
);

const isDraft = article => (
  !article.published_at || new Date() < new Date(article.published_at)
);

const CategoryTag = ({ label = 'News' }) => (
  <span className="bbc-tag">{label}</span>
);

const DraftTag = ({ article, isEditor }) => {
  if (!isEditor || !isDraft(article)) return null;
  return <span className="bbc-tag bbc-tag--draft">Draft</span>;
};

const Meta = ({ article }) => (
  <div className="bbc-meta">
    <span className="bbc-meta-date">{articleDate(article)}</span>
    {article.creator_name && (
      <>
        <span className="bbc-meta-sep" aria-hidden="true">|</span>
        <span className="bbc-meta-author">{article.creator_name}</span>
      </>
    )}
  </div>
);

const EditBtn = ({ article, isEditor }) => {
  if (!isEditor) return null;
  return (
    <Button
      variant="outline-secondary"
      size="sm"
      className="bbc-edit-btn"
      onClick={(e) => {
        e.stopPropagation();
        Aviator.navigate(`/home/newseditor/${article.key}`);
      }}
    >
      <i className="fa fa-pencil me-1" />Edit
    </Button>
  );
};

const ReadCue = () => (
  <span className="bbc-read" aria-hidden="true">
    Read full story
    <i className="fa fa-angle-right ms-2" />
  </span>
);

const articleNavProps = (article) => {
  const go = () => Aviator.navigate(`/home/newsroom/${article.key}`);
  const onKey = (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      go();
    }
  };
  return {
    role: 'link',
    tabIndex: 0,
    onClick: go,
    onKeyDown: onKey,
    'aria-label': article.title,
  };
};

const FeaturedArticle = ({ article, isEditor }) => (
  <article className="bbc-featured bbc-clickable" {...articleNavProps(article)}>
    <Cover article={article} className="bbc-featured-media" />
    <div className="bbc-featured-body">
      <div className="bbc-tag-row">
        <CategoryTag label="Featured" />
        <DraftTag article={article} isEditor={isEditor} />
      </div>
      <h2 className="bbc-featured-title">{article.title}</h2>
      <p className="bbc-featured-excerpt">{article.firstParagraph}…</p>
      <Meta article={article} />
      <div className="bbc-actions">
        <ReadCue />
        <EditBtn article={article} isEditor={isEditor} />
      </div>
    </div>
  </article>
);

const NewsItem = ({ article, isEditor }) => (
  <article className="bbc-row bbc-clickable" {...articleNavProps(article)}>
    <Cover article={article} className="bbc-row-media" />
    <div className="bbc-row-body">
      <div className="bbc-tag-row">
        <CategoryTag />
        <DraftTag article={article} isEditor={isEditor} />
      </div>
      <h3 className="bbc-row-title">{article.title}</h3>
      <p className="bbc-row-excerpt">{article.firstParagraph}…</p>
      <Meta article={article} />
      <div className="bbc-actions">
        <ReadCue />
        <EditBtn article={article} isEditor={isEditor} />
      </div>
    </div>
  </article>
);

const NewsList = ({ articles, isEditor }) => {
  if (!articles.length) return null;
  return (
    <div className="bbc-list">
      {articles.map(article => (
        <NewsItem key={`news_row_${article.key}`} article={article} isEditor={isEditor} />
      ))}
    </div>
  );
};

const monthKey = (article) => {
  const date =
    article.published_at && article.published_at !== ''
      ? article.published_at
      : article.created_at;
  return moment(date).format('YYYY-MM');
};

const NewsTimeline = ({ articles, isEditor }) => {
  if (!articles.length) return null;
  const grouped = groupBy(articles, monthKey);
  return (
    <div className="bbc-timeline">
      {Object.keys(grouped).map((key) => (
        <section key={key} className="bbc-timeline-month">
          <header className="bbc-month-header">
            <h2>{moment(key, 'YYYY-MM').format('MMMM YYYY')}</h2>
          </header>
          <NewsList articles={grouped[key]} isEditor={isEditor} />
        </section>
      ))}
    </div>
  );
};

NewsTimeline.propTypes = {
  articles: PropTypes.arrayOf(articleShape).isRequired,
  isEditor: PropTypes.bool.isRequired,
};

const ShowMoreButton = ({ onClick }) => (
  <div className="bbc-show-more">
    <Button variant="outline-secondary" onClick={onClick}>
      Show more
    </Button>
  </div>
);

ShowMoreButton.propTypes = {
  onClick: PropTypes.func.isRequired,
};

const EmptyState = () => (
  <div className="bbc-empty">
    <BackSoonPage />
  </div>
);

export default class RepoNewsroom extends Component {
  constructor(props) {
    super(props);
    this.state = {
      articles: PublicStore.getState().articles || [],
      isEditor: false,
      visibleCount: PAGE_SIZE,
    };
    this.onChange = this.onChange.bind(this);
    this.initial = this.initial.bind(this);
    this.showMore = this.showMore.bind(this);
  }

  componentDidMount() {
    this.initial();
    PublicStore.listen(this.onChange);
    PublicActions.articles();
  }

  componentWillUnmount() {
    PublicStore.unlisten(this.onChange);
  }

  onChange(state) {
    if (state.articles) this.setState({ articles: state.articles });
    if (state.isEditor) this.setState({ isEditor: state.isEditor });
  }

  initial() {
    ArticleFetcher.initial().then((result) => {
      this.setState({ isEditor: result?.is_article_editor || false });
    });
  }

  showMore() {
    this.setState((prev) => ({ visibleCount: prev.visibleCount + PAGE_SIZE }));
  }

  render() {
    const { isEditor, visibleCount } = this.state;
    let { articles } = this.state;

    articles = isEditor
      ? articles
      : articles.filter(d => new Date() > new Date(d.published_at));
    articles = orderBy(
      articles,
      o => (o.published_at && o.published_at !== '' ? o.published_at : o.created_at),
      'desc'
    );

    const hasArticles = articles.length > 0;
    const remainingArticles = slice(articles, 1);
    const visibleArticles = slice(remainingArticles, 0, visibleCount);
    const hasMore = visibleCount < remainingArticles.length;

    return (
      <div className="bbc-newsroom">
        <div className="bbc-bar" aria-hidden="true" />
        <Container fluid className="bbc-container">
          <div className="bbc-page">
            <header className="bbc-masthead">
              <h1>Newsroom</h1>
              <p>Announcements, releases and updates from the Chemotion Repository.</p>
            </header>

            {hasArticles ? (
              <>
                <FeaturedArticle article={articles[0]} isEditor={isEditor} />
                <NewsTimeline articles={visibleArticles} isEditor={isEditor} />
                {hasMore && <ShowMoreButton onClick={this.showMore} />}
              </>
            ) : (
              <EmptyState />
            )}
          </div>
        </Container>
      </div>
    );
  }
}
