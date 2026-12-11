# frozen_string_literal: true

require 'net/ftp'
require 'stringio'

# `Net::FTP` is stdlib, not autoloadable, and nothing in the dependency tree
# requires it. `Net` itself is always loaded (net/http), so a bare
# `class Net::FTP` — as app/models/publication.rb and
# app/models/concerns/publishing.rb both used to write — does not reopen the
# stdlib class: it *defines a brand new one* under `Net`, whose only instance
# method is `puttextcontent`. `Net::FTP.new` still succeeds (it is a plain
# Object subclass), so the shadowing only surfaces on the next call:
#
#   NoMethodError: undefined method `connect' for #<Net::FTP:0x...>
#     app/jobs/chemotion_embargo_pubchem_job.rb:132:in `send_pubchem'
#
# Requiring net/ftp before the reopen makes the constant real, so this extends
# the stdlib class instead of replacing it. Keeping the patch here — rather
# than inside a model — also keeps it out of the autoload path, where a reload
# would re-run it against whatever `Net::FTP` happened to exist at the time.
module Net
  class FTP
    # Upload a String in ASCII mode. The stdlib only offers `puttextfile`,
    # which requires the content to already be a file on disk.
    def puttextcontent(content, remotefile, &block)
      f = StringIO.new(content)
      begin
        storlines("STOR #{remotefile}", f, &block)
      ensure
        f.close
      end
    end
  end
end
