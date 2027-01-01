require "pango"

module Mcc2
  # Fonts installed on this computer and the selection of a suitable one
  module Fonts
    FontInfo = Data.define :font_family, :font_weight, :font_style, :font_stretch

    # Fonts for new objects in order of preference
    #
    # Arial is part of Windows and macOS.
    # Liberation Sans is part of most Linux distributions and of LibreOffice.
    # It has the same character widths as Arial, just like Arimo and Nimbus Sans.
    # "Sans" is an alias of Pango, which is mapped to a different font on each computer.
    # So it's always found, but the layout can look different there.
    PREFERRED = ["Arial", "Liberation Sans", "Arimo", "Nimbus Sans", "DejaVu Sans", "Sans"].freeze

    # Font families with identical character widths, so that they can replace each other without changing the layout
    SAME_WIDTH = ["Arial", "Liberation Sans", "Arimo", "Nimbus Sans"].freeze

    # Hash of all installed fonts with the font name as key and the FontInfo as value
    def self.installed
      @installed ||= begin
        fm = PangoCairo::FontMap.default
        fm.families.flat_map do |f|
          f.faces.map do |ff|
            [ff.describe.to_s, FontInfo.new(f.name, ff.describe.weight.to_i, ff.describe.style.nick, ff.describe.stretch.nick)]
          end
        end.to_h.freeze
      end
    end
    # Determine the fonts now, before font files of layouts are added to the font map
    installed

    # Name of a font, that is installed on this computer and likely on other computers, too
    def self.default_name(available = installed.keys)
      PREFERRED.find { |font| available.include?(font) } || available.first || PREFERRED.first
    end

    # Find an installed replacement with the same character widths and the same style (like "Bold")
    #
    # Returns +nil+ if the font is installed or if there is no such replacement.
    def self.substitute_name(font, available = installed.keys)
      return if available.include?(font)

      family = SAME_WIDTH.find { |f| font == f || font.to_s.start_with?("#{f} ") }
      return unless family

      style = font.delete_prefix(family)
      SAME_WIDTH.map { |f| f + style }.find { |f| available.include?(f) }
    end
  end
end
