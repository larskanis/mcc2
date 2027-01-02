require "json"
require "libcx320"
require "mcc2_c_helper"
require 'cairo'

module Mcc2
  module Printer
    class PrinterCx320Direct < CardPrinter
      include SvgDrawer

      # the margins outside of the card, which may be printed on at most (required for full-surface images)
      def card_margin_left
        0.8
      end

      def card_margin_right
        0.8
      end

      def card_margin_top
        0.8
      end

      def card_margin_bottom
        0.8
      end

      #--------------------------------------------------------------------------------------------------------------

      PrintLayers = {
        0 => :YMC,
        1 => :K,
        2 => :UV,
        3 => :PeelOff
      }

      def initialize(*args)
        super
        @first_card = true
      end

      def print_card(layout_file, row)
        chip = layout_file.build_chip_instance

        self.dpi = 300
        duplex = layout_file.get_attr_value(S_DUPLEX) == S_TRUE
        x_offset = layout_file.get_attr_value(S_X_OFFSET).to_f
        y_offset = layout_file.get_attr_value(S_Y_OFFSET).to_f
        parallel = case layout_file.get_attr_value(S_CX320_PARALLEL_PRINT)
        when "off" then false
        when "on" then true
        when "second_card" then !@first_card
        else raise("invalid value for attr #{S_CX320_PARALLEL_PRINT}")
        end

        config = JSON.parse(layout_file.get_attr_value(S_CX320_CONFIG))

        front_layers = layout_file.get_layers_of_page(0)
        front_planes = generate_image_planes(layout_file, row, 0, front_layers, x_offset, y_offset)
        front_layer_syms = front_layers.map { |l| PrintLayers[l] }.compact.uniq

        if duplex
          back_layers = layout_file.get_layers_of_page(1)
          back_planes = generate_image_planes(layout_file, row, 1, back_layers, x_offset, y_offset)
          back_layer_syms = back_layers.map { |l| PrintLayers[l] }.compact.uniq
        end

        open_printer(layout_file) do |dev|
          write_config(config, dev)

          while_busy do
            dev.load_card(chip ? :contactless : :retransfer, false, false, parallel)
          end

          begin
            front_planes.each do |plane, data|
              dev.image_out(plane, data, 0) if data
            end

            if parallel
              # run printing in parallel to load_card and chip
              while_busy do
                dev.print(front_layer_syms, 0, parallel)
              end
            end

            if chip
              wait_for_card_position(dev, :contactless)
              begin
                # Card personalization
                chip.pers_chip(row)
              rescue Exception
                ignore_all_errors do
                  while_busy do
                    dev.move_card(:eject, false, false, true)
                  end
                end
                raise
              end

              while_busy do
                dev.move_card(:retransfer, false)
              end
            end

            if !parallel
              dev.print(front_layer_syms, 0)
            end

            if duplex
              while_busy do
                dev.retransfer_and_turn(parallel)
              end

              back_planes.each do |plane, data|
                dev.image_out(plane, data, 1) if data
              end

              while_busy do
                dev.print(back_layer_syms, 1, parallel)
              end
            end
            while_busy do
              dev.retransfer_and_eject(parallel)
            end
          rescue
            ignore_all_errors do
              while_busy do
                dev.move_card(:eject, false, false, true)
              end
            end
            raise
          end
        end

        @first_card = false
        true
      end

      # Returns the image data with 4 bytes per pixel in the order BGRA
      def draw_image_data(layout_file, row, page, layers, x_offset, y_offset)
        image_width, image_height = 1036, 664
        Cairo::ImageSurface.new(Cairo::FORMAT_RGB24, image_width, image_height) do |surface|
          surface.set_fallback_resolution(dpi, dpi)
          Cairo::Context.new(surface) do |context|
            context.set_source_rgb(1.0, 1.0, 1.0) # make white background
            context.paint

            draw_page(context, image_width, image_height) do |svg|
              tra = Transformation.new
              draw(svg, tra.translate(mm(x_offset).round, mm(y_offset).round), layout_file, false, nil, row, page, layers: layers)
            end
          end

          return surface.data
        end
      end

      def generate_image_planes(layout_file, row, page, layers, x_offset, y_offset)
        if layers.include?(0)
          bgra = draw_image_data(layout_file, row, page, [0], x_offset, y_offset)
          data_c, data_m, data_y = Mcc2CHelper.bgra_to_cmy(bgra)
        end

        data_k, data_uv, data_peeloff = [1, 2, 3].map do |layer|
          Mcc2CHelper.bgra_to_mask(draw_image_data(layout_file, row, page, [layer], x_offset, y_offset)) if layers.include?(layer)
        end

        [data_c, data_m, data_y, data_k, data_uv, data_peeloff].each do |data|
          raise "internal error unexpected size #{data.bytesize}" if data && data.bytesize != 1036 * 664
        end

        {
          C: data_c,
          M: data_m,
          Y: data_y,
          K: data_k,
          UV: data_uv,
          PeelOff: data_peeloff
        }
      end

      def while_busy
        yield
      rescue LibCX320::ErrorHandling::BusyError
        puts "Printer busy"
        sleep 0.1
        retry
      end

      def ignore_all_errors
        yield
      rescue => e
        puts "Ignore error: #{e.class} #{e}"
      end

      def wait_for_card_position(dev, pos)
        while while_busy { dev.get_current_card_position }[:position] != pos
          puts "Wait for card position #{pos}"
          sleep 0.1
        end
      end

      def open_printer(layout_file)
        printer_klass = LibCX320.const_get(layout_file.get_attr_value(S_CX320_DRIVER))
        printer_nr = layout_file.get_attr_value(S_CX320_PRINTER_NR).to_i
        dev = printer_klass.devices[printer_nr]
        raise "Printer #{printer_nr} not found" unless dev

        begin
          while_busy do
            dev.ready?
          end
          yield dev
        ensure
          dev.close
        end
      end

      def run_command(&)
        open_printer(layout_file, &)
      end

      def write_config(config, dev)
        # Read the current config and compare it with the stored config
        attrs = dev.mode_sense(:print) + dev.mode_sense(:ink) + dev.mode_sense(:mag) + dev.log_sense(:log)
        config_changed = attrs.find do |attr|
          value = config[attr.name.to_s]
          value && value != attr.value
        end
        if config_changed
          # If no config value is stored, fall back to the value read from the printer
          config = attrs.select(&:writeable).map do |attr|
            value = config[attr.name.to_s]
            [attr.name.to_s, value || attr.value]
          end

          # store new config in the printer
          dev.mode_select(:print, config.select { |k, v| k.to_s =~ /^print_/ })
          dev.mode_select(:mag, config.select { |k, v| k.to_s =~ /^mag_/ })

          dev.rezero_unit
          begin
            dev.ready?
          rescue LibCX320::ErrorHandling::MediumChanged
          end
        end
      end
    end
  end
end
