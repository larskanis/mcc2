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

    @font_maps = {}.compare_by_identity
    @font_maps_mutex = Mutex.new

    # The font map of Pango for the current thread
    #
    # Always use this method instead of PangoCairo::FontMap.default .
    # Pango keeps one font map per thread and returns the same one each time, but the Ruby object of it is not
    # protected from the garbage collector. So it could be returned, although it's about to be freed, which crashed.
    # Therefore keep a reference until the thread has ended and nobody else uses the font map.
    def self.pango_font_map
      font_map = PangoCairo::FontMap.default
      @font_maps_mutex.synchronize do
        unless @font_maps.key?(font_map)
          @font_maps.delete_if { |fm, _| fm.ref_count == 1 }
          @font_maps[font_map] = true
        end
      end
      font_map
    end

    # Hash of all installed fonts with the font name as key and the FontInfo as value
    def self.installed
      @installed ||= begin
        fm = pango_font_map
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
