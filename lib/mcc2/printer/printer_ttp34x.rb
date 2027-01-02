require "mcc2_c_helper"
require 'cairo'

module Mcc2
  module Printer
    class PrinterTTP34x < CardPrinter
      include SvgDrawer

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
        self.dpi = layout_file.get_attr_value(S_TTP34XPRINTER_DPI).to_f

        page_commands = layout_file.get_attr_value(S_TTP34XPRINTER_PAGE_COMMANDS)
        page_width = layout_file.get_attr_value(S_WIDTH).to_f
        page_height = layout_file.get_attr_value(S_HEIGHT).to_f
        draw_pos_x = layout_file.get_attr_value(S_X_OFFSET).to_f
        draw_pos_y = layout_file.get_attr_value(S_Y_OFFSET).to_f
        image_width = mm(page_width - draw_pos_x).round
        image_height = mm(page_height - draw_pos_y).round

        surface = Cairo::ImageSurface.new(Cairo::FORMAT_RGB24, image_width, image_height)
        surface.set_fallback_resolution(dpi, dpi)
        Cairo::Context.new(surface) do |context|
          context.set_source_rgb(1.0, 1.0, 1.0) # make white background
          context.paint

          draw_page(context, image_width, image_height) do |svg|
            tra = Transformation.new
            draw(svg, tra, layout_file, false, nil, row, 0)
          end
        end

        page_commands.gsub!("\\e", "\e")
        page_commands.gsub!("\n", "\r\n")
        page_commands.gsub!("%PAGE_WIDTH_MM%", page_width.to_s)
        page_commands.gsub!("%PAGE_HEIGHT_MM%", page_height.to_s)
        page_commands.gsub!("%PAGE_WIDTH_PX%", mm(page_width).to_i.to_s)
        page_commands.gsub!("%PAGE_HEIGHT_PX%", mm(page_height).to_i.to_s)
        page_commands.gsub!("%PAGE_OFFSET_X_MM%", draw_pos_x.to_s)
        page_commands.gsub!("%PAGE_OFFSET_Y_MM%", draw_pos_y.to_s)
        page_commands.gsub!("%PAGE_OFFSET_X_PX%", mm(draw_pos_x).to_i.to_s)
        page_commands.gsub!("%PAGE_OFFSET_Y_PX%", mm(draw_pos_y).to_i.to_s)

        page_commands.gsub!("%IMAGE_LEN_DATA_PCX%") do
          # we have to invert the colors, since TTP apparently prints the negative !!!
          data = Mcc2CHelper.bgra_to_pcx(surface.data, image_width, image_height, negative: true)
          "#{data.bytesize},#{data}"
        end

        open_socket(layout_file) do |sock|
          sock.write page_commands
        end

        true
      end

      #--------------------------------------------------------------------------------------------------------------

      def open_socket(layout_file)
        dev = layout_file.get_attr_value(S_TTP34XPRINTER_DEVICE)
        sock = File.open(dev, "wb")
        if block_given?
          begin
            return yield(sock)
          ensure
            sock.close
          end
        end
        sock
      end
      private :open_socket

      def send_command(layout_file, data, &block)
        open_socket(layout_file) do |sock|
          sock.write data
          yield sock if block
        end
      end
    end
  end
end
