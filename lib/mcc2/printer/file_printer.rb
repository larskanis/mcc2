require 'cairo'
require "gdk_pixbuf2"
require "stringio"

module Mcc2
  module Printer
    class FilePrinter < CardPrinter
      include SvgDrawer

      def initialize
        super
        @image_idx = 0
        @context = nil
      end

      # the margins outside of the card, which may be printed on at most (required for full-surface images)
      def card_margin_left
        0
      end

      def card_margin_right
        0
      end

      def card_margin_top
        0
      end

      def card_margin_bottom
        0
      end

      #--------------------------------------------------------------------------------------------------------------

      def print_card(layout_file, row)
        chip = layout_file.build_chip_instance
        @layout_file = layout_file
        self.dpi = @layout_file.get_attr_value(S_FILEPRINTER_DPI).to_f

        print_page(row, 0)
        if layout_file.get_attr_value(S_DUPLEX) == S_TRUE
          print_page(row, 1)
        end

        chip&.pers_chip(row)

        @image_idx += 1

        true
      end

      def print_page(row, page_nr)
        page_width = @layout_file.get_attr_value(S_WIDTH).to_f
        page_height = @layout_file.get_attr_value(S_HEIGHT).to_f
        draw_pos_x = @layout_file.get_attr_value(S_X_OFFSET).to_f
        draw_pos_y = @layout_file.get_attr_value(S_Y_OFFSET).to_f
        image_width = mm(page_width).round
        image_height = mm(page_height).round

        row_idx = row["row_number"] if row
        documentName = @layout_file.get_attr_value(S_FILEPRINTER_SAVE_AS).gsub("%i", @image_idx.to_s).gsub("%p", page_nr.to_s).gsub("%d", row_idx.to_s)
        documentName = @layout_file.expand_path(documentName)
        fileext = File.extname(documentName).downcase
        page_label_var = @layout_file.get_attr_value(S_FILEPRINTER_PAGE_LABEL)
        page_label = DataMan.replace_variables(page_label_var, row)

        change_context = @last_documentName != documentName
        if @context
          if change_context
            @context.finish_print
            @context = nil
          else
            @context.show_page
          end
        end

        if !@context
          if %w[.pdf].include?(fileext)
            surface = Cairo::PDFSurface.new(documentName, mm_to_pt(page_width), mm_to_pt(page_height))
            surface.set_fallback_resolution(dpi, dpi)
            surface.define_singleton_method(:finish_print){ finish }
          elsif %w[.png].include?(fileext)
            surface = Cairo::ImageSurface.new(Cairo::FORMAT_ARGB32, image_width, image_height)
            surface.define_singleton_method(:finish_print) do
              write_to_png(documentName)
              finish
            end
          elsif %w[.svg].include?(fileext)
            surface = Cairo::SVGSurface.new(documentName, image_width, image_height)
            surface.define_singleton_method(:finish_print){ finish }
          else
            format = find_pixbuf_format(fileext)
            opaque = OPAQUE_FORMATS.include?(format)
            surface = Cairo::ImageSurface.new(opaque ? Cairo::FORMAT_RGB24 : Cairo::FORMAT_ARGB32, image_width, image_height)
            if opaque
              # The background would be black otherwise
              Cairo::Context.new(surface) do |context|
                context.set_source_rgb(1.0, 1.0, 1.0)
                context.paint
              end
            end
            save_options = pixbuf_save_options(format)
            surface_to_pixbuf = method(:surface_to_pixbuf)
            pixels_per_meter = (dpi / 0.0254).round
            surface.define_singleton_method(:finish_print) do
              pixbuf = surface_to_pixbuf.call(self, opaque)
              pixbuf.save(format, filename: documentName, **save_options)
              # gdk-pixbuf can not set the resolution of BMP files, which is stored in pixels per meter
              File.binwrite(documentName, [pixels_per_meter, pixels_per_meter].pack("VV"), 38) if format == "bmp"
              finish
            end
          end
          @context = Cairo::Context.new(surface)
          @context.define_singleton_method(:finish_print) do
            target.finish_print
          end
        end

        if @context.target.is_a?(Cairo::PDFSurface)
          page_size = [mm_to_pt(page_width), mm_to_pt(page_height)]
          # Add the page label with a postfix " " to bypass cairos numerification in split_label():
          # https://gitlab.freedesktop.org/cairo/cairo/-/blob/master/src/cairo-pdf-interchange.c?ref_type=heads#L1426
          @context.target.set_page_label(page_label+" ") unless page_label.empty?
        end
        draw_page(@context, image_width, image_height, page_size: page_size) do |svg|
          tra = Transformation.new
          draw(svg, tra.translate(mm(draw_pos_x).round, mm(draw_pos_y).round), layout_file, false, nil, row, page_nr)
        end

        @last_documentName = documentName
      end

      # Image formats written with white background instead of transparency
      #
      # TIFF is included, since gdk-pixbuf doesn't mark the alpha channel as such, so that many programs ignore it.
      OPAQUE_FORMATS = %w[jpeg bmp tiff]

      # Returns the name of the gdk-pixbuf format for the file extension
      def find_pixbuf_format(fileext)
        formats = GdkPixbuf::Pixbuf.formats.select(&:writable?)
        format = formats.find { |f| f.extensions.include?(fileext.delete_prefix(".")) }
        return format.name if format

        supported = (%w[pdf png svg] + formats.flat_map(&:extensions)).uniq.sort.join(", ")
        raise PrintError, I18n.t(:fileprinter_unknown_format, default: "Files of type '%{type}' can not be written. Supported types are: %{supported}", type: fileext, supported: supported)
      end

      # Use an image format in memory to convert the pixel format of cairo to that of gdk-pixbuf
      def surface_to_pixbuf(surface, opaque)
        if opaque
          # BMP files with 32 bits per pixel have the same pixel format as cairo, which is much faster than PNG
          surface.flush
          pixels = surface.data
          header = ["BM", 54 + pixels.bytesize, 0, 54].pack("a2VVV")
          # The negative height is for rows from top to bottom
          header << [40, surface.width, -surface.height, 1, 32, 0, pixels.bytesize, 0, 0, 0, 0].pack("Vl<l<vvVVVVVV")
          data = header << pixels
        else
          io = StringIO.new("".b)
          surface.write_to_png(io)
          data = io.string
        end
        loader = GdkPixbuf::PixbufLoader.new
        loader.write(data)
        loader.close
        loader.pixbuf
      end

      def pixbuf_save_options(format)
        resolution = {"x-dpi": dpi.round.to_s, "y-dpi": dpi.round.to_s}
        case format
        when "jpeg" then {quality: "92", **resolution}
        when "tiff" then resolution
        else {}
        end
      end

      def close
        @context&.finish_print
      end
    end
  end
end
