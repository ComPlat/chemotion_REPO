# frozen_string_literal: true

require 'rails_helper'

describe RefreshCompoundOpenDataJob do
  let(:conn) { ActiveRecord::Base.connection }

  def cached_xids
    conn.select_values("SELECT x_data ->> 'xid' FROM compound_open_data_caches ORDER BY 1")
  end

  def cache!(xid)
    conn.execute(<<~SQL.squish)
      INSERT INTO compound_open_data_caches (x_data, synced_at)
      VALUES ('{"xid": "#{xid}"}', NOW())
    SQL
  end

  # The test DB has no postgres_fdw server, so a plain table under the foreign
  # table's name stands in for the Compound Platform. DDL is transactional, so
  # the per-example transaction drops it again.
  def remote!(*xids)
    columns = described_class::COLUMNS.join(', ')
    conn.execute("CREATE TABLE compound_open_data AS SELECT #{columns} FROM compound_open_data_caches WITH NO DATA")
    xids.each_with_index do |xid, i|
      conn.execute(<<~SQL.squish)
        INSERT INTO compound_open_data (x_id, x_data, x_inchikey)
        VALUES (#{i + 1}, '{"xid": "#{xid}", "group": "Example Group"}', 'KEY-#{xid}')
      SQL
    end
  end

  it 'leaves the copy alone where no remote table exists' do
    cache!('X1')

    described_class.perform_now

    expect(cached_xids).to eq(['X1'])
  end

  it 'replaces the copy with the remote rows' do
    cache!('GONE')
    remote!('X1', 'X2')

    described_class.perform_now

    expect(cached_xids).to eq(%w[X1 X2])
    expect(CompoundOpenData.pluck(:x_inchikey)).to contain_exactly('KEY-X1', 'KEY-X2')
    expect(conn.select_value('SELECT COUNT(*) FROM com_xvial(true)')).to eq(2)
  end

  it 'keeps the previous copy when the remote cannot be read' do
    cache!('X1')
    remote!('X2')
    allow(conn).to receive(:execute).and_call_original
    allow(conn).to receive(:execute).with(/INSERT INTO compound_open_data_caches/)
                                    .and_raise(ActiveRecord::StatementInvalid, 'user mapping not found')

    expect { described_class.perform_now }.to raise_error(ActiveRecord::StatementInvalid)
    expect(cached_xids).to eq(['X1'])
  end
end
