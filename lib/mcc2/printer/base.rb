module Mcc2
  module Printer
    class Base
      class PrintError < RuntimeError
      end

      class ResourceNotFoundError < PrintError
      end

      class InvalidBarcodeData < PrintError
      end

      class DpiDoesntMatch < PrintError
      end

      class Transformation
        def initialize(x = 0.0, y = 0.0, a = 0.0)
          @x = x
          @y = y
          @a = a
        end

        def translate(x, y)
          self.class.new @x + x * Math.cos(@a * Math::PI / 180) - y * Math.sin(@a * Math::PI / 180),
            @y + y * Math.cos(@a * Math::PI / 180) + x * Math.sin(@a * Math::PI / 180),
            @a
        end

        # rotate by 'a' degree
        def rotate(a)
          self.class.new @x, @y, @a + a
        end

        def vector2d
          Vector2d.new(@x, @y)
        end

        def inverse
          i = self.class.new 0.0, 0.0, -a
          i.translate(x, y).rotate(a)
        end

        attr_reader :x
        attr_reader :y
        attr_reader :a
      end

      class Vector2d
        def initialize(x, y)
          @x = x
          @y = y
        end

        attr_reader :x
        attr_reader :y
      end

      attr_reader :default_width
      attr_reader :default_height
      attr_reader :default_x_offset
      attr_reader :default_y_offset
      attr_reader :dpi
      attr_accessor :layout_file

      def initialize
        @dpi = 300
        @default_x_offset = 0.0
        @default_y_offset = 0.0
      end

      def dpi=(v)
        v = v.to_f
        if layout_file
          barcode_dpi = layout_file.get_attr_value(S_BARCODE_DPI).to_f
          unless ((barcode_dpi - 0.009)..(barcode_dpi + 0.009)) === v
            raise DpiDoesntMatch, I18n.t(:preview_dpi_and_print_differ, default: "The barcode DPI for the preview (%{preview_dpi}) and the print version (%{print_dpi}) differ. Please adjust the DPI and re-check the barcodes!", preview_dpi: format("%0.1f", barcode_dpi), print_dpi: format("%0.1f", v))
          end
        end
        @dpi = v
      end

      # mm to px
      def mm(l)
        @dpi / 25.4 * l
      end

      # points to px
      def pt(l)
        @dpi / 72.0 * l
      end

      def mm_to_pt(mm)
        mm / 25.4 * 72.0
      end

      def px_to_mm(px)
        px * 25.4 / @dpi
      end

      def print_page(hPrinter, layout_file, row, page_nr, page_width = default_width, page_height = default_height)
        raise "not implemented"
      end

      def max_pages
        1
      end

      def can_duplex?
        false
      end

      def has_magstripe_engine?
        false
      end
      #--------------------------------------------------------------------------------------------------------------

      def has_contactless_engine?
        false
      end
      #--------------------------------------------------------------------------------------------------------------

      def has_contact_engine?
        false
      end
      #--------------------------------------------------------------------------------------------------------------

      # dies ist nur ein Platzhalter, die eigentlichen Methoden müssen bei den jeweiligen Druckern definiert werden
      def personalize_ms(hPrinter)
      end
      #--------------------------------------------------------------------------------------------------------------

      def set_duplex(hPrinter, state)
        raise "not implemented"
      end

      def svg_builder(**kwargs)
        Nokogiri::XML::Builder.new do |svg|
          svg.svg(xmlns: 'http://www.w3.org/2000/svg', **kwargs ) do
            yield svg
          end
        end.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::NO_DECLARATION)
      end

      def close
      end
    end
  end
end
