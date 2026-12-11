const webpack = require('webpack');

module.exports = {
  resolve: {
    extensions: ['.json', '...'],
    alias: {
      process: 'process/browser',
    },
    fallback: {
      util: require.resolve('util/'),
      querystring: require.resolve('querystring-es3'),
      stream: false,
      'process/browser': require.resolve('process/browser'),
    },
  },
  plugins: [
    // SENTRY_FRONTEND_DSN / SENTRY_FRONTEND_SAMPLE_RATE used to be baked in
    // here. They never worked: bin/shakapacker does not load dotenv, so .env
    // reaches Ruby but not the build, and both baked as undefined. They are
    // injected at request time by application.haml instead.
    new webpack.DefinePlugin({
      'process.version': JSON.stringify(process.version),
    }),
    new webpack.ProvidePlugin({
      process: 'process/browser',
    }),
  ],
  module: {
    rules: [
      {
        test: /\.md$/,
        use: 'raw-loader',
      },
    ],
  },
};
