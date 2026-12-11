# frozen_string_literal: true

# LibSass parses a .css file pulled in by `@import` as SCSS, so a CSS math
# function such as `min(var(--a), var(--b))` runs as the Sass min() and the
# whole stylesheet fails to compile ("is not a number for `min'"); ag-grid 33's
# ag-grid.css has two. Inside calc() LibSass leaves the call alone, also when
# the production :sass compressor re-reads the output, and browsers treat
# calc(min(...)) the same as min(...).
module SasscCssMathFunctions
  # min( / max( as a function of its own: not minmax(, not a custom-min(.
  CSS_MATH = /(?<![\w-])(?:min|max)\(/.freeze

  def self.wrap(css)
    out = +''
    pos = 0
    while (match = CSS_MATH.match(css, pos))
      close = closing_paren(css, match.end(0) - 1)
      break unless close

      out << css[pos...match.begin(0)] << 'calc(' << css[match.begin(0)..close] << ')'
      pos = close + 1
    end
    out << css[pos..]
  end

  def self.closing_paren(css, open)
    depth = 0
    (open...css.length).each do |i|
      depth += 1 if css[i] == '('
      depth -= 1 if css[i] == ')'
      return i if depth.zero?
    end
    nil
  end

  def import_for(full_path, parent_dir, options)
    css = File.read(full_path)
    return super unless CSS_MATH.match?(css)

    SassC::Importer::Import.new(full_path.delete_suffix('.css'), source: SasscCssMathFunctions.wrap(css))
  end
end

SassC::Rails::Importer::CSSExtension.prepend(SasscCssMathFunctions)
