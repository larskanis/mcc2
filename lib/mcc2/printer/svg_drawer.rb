require "i18n"
require "ttfunk"
require "pango"
require "cairo"
require "gdk_pixbuf2"
require "stringio"

using Mcc2::CompatMatchDataByteOffsets

module Mcc2
  module Printer
  module SvgDrawer
    include CairoImages

    class ObjRectangle
      def initialize(v1, v2, v3, v4, obj_id)
        @v1 = v1
        @v2 = v2
        @v3 = v3
        @v4 = v4
        @obj_id = obj_id
      end

      private def sign(p1, p2, p3)
        (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
      end

      def point_inside(pt)
        d1 = sign(pt, @v1, @v2)
        d2 = sign(pt, @v2, @v3)
        d3 = sign(pt, @v3, @v4)
        d4 = sign(pt, @v4, @v1)

        has_neg = (d1 < 0) || (d2 < 0) || (d3 < 0) || (d4 < 0)
        has_pos = (d1 > 0) || (d2 > 0) || (d3 > 0) || (d4 > 0)

        !(has_neg && has_pos)
      end

      attr_reader :obj_id
    end

    class ObjRectangeList
      def initialize
        @objs = []
      end

      def add(rect)
        if rect.is_a?(self.class)
          @objs += rect.objs
        else
          @objs << rect
        end
      end

      def point_inside(pt)
        @objs.select do |obj|
          obj.point_inside(pt)
        end
      end

      attr_reader :objs
    end

    def width_with_margins(width)
      width + card_margin_left + card_margin_right
    end

    def height_with_margins(height)
      height + card_margin_bottom + card_margin_top
    end

    private def fontinfo_from_file(font_path)
      ttf = TTFunk::File.open(font_path)

      # Extract names from the 'name' table
      # ttfunk groups strings by name_id. We fetch the English (US) strings primarily.
      names = ttf.name

      # Helper to get the English string for a specific Name ID
      get_name = lambda do |instances|
        return nil if instances.empty?

        # Try to find English (Language ID 1033 or 0)
        raw_string = instances.find { |s| s.language_id == 1033 || s.language_id == 0 } || instances.first
        # Determine Ruby-compatible encoding based on TTF Platform Specs
        ruby_encoding = case raw_string.platform_id
                        when 0, 3 # Unicode (0) or Microsoft (3) use UTF-16BE/UCS-2
                          'UTF-16BE'
                        when 1    # Macintosh (1) typically uses MacRoman
                          'MacRoman'
                        else
                          'ASCII-8BIT' # Fallback for raw byte manipulation
                        end
        utf8_string = raw_string.encode('UTF-8', ruby_encoding, invalid: :replace, undef: :replace)
        # Strip null bytes that occasionally bleed through from malformed sub-tables
        utf8_string.gsub("\u0000", '').strip
      end

      # Fetch the specific Name IDs
      font_family_id1       = get_name.call(names.font_family)  # Font Family Name (Legacy)
      font_subfamily_id2    = get_name.call(names.font_subfamily)  # Font Subfamily Name (Legacy)
      pref_family_id16      = get_name.call(names.preferred_family) # Typographic/Preferred Family
      pref_subfamily_id17   = get_name.call(names.preferred_subfamily) # Typographic/Preferred Subfamily

      # 1. Map font-family (Prefer ID 16, fallback to ID 1)
      css_family = pref_family_id16 || font_family_id1

      # 2. Map font-weight (Read directly from the numeric OS/2 table usWeightClass)
      # Fallback to checking the Subfamily strings if OS/2 table is missing
      css_weight = 400
      if ttf.os2
        css_weight = ttf.os2.weight_class
        css_width = {
            1 => 'ultra-condensed',
            2 => 'extra-condensed',
            3 => 'condensed',
            4 => 'semi-condensed',
            5 => 'normal',
            6 => 'semi-expanded',
            7 => 'expanded',
            8 => 'extra-expanded',
            9 => 'ultra-expanded',
          }[ttf.os2.width_class]
      else
        subfamily_str = (pref_subfamily_id17 || font_subfamily_id2 || '').downcase
        css_weight = 700 if subfamily_str.include?('bold')
        css_weight = 300 if subfamily_str.include?('light')
      end

      # 3. Map font-style (Check head table macStyle or parse Subfamily strings)
      if ttf.header.mac_style
        is_italic = (ttf.header.mac_style & 2) != 0 # Bit 1 represents Italic
      else
        subfamily_str = (pref_subfamily_id17 || font_subfamily_id2 || '').downcase
        is_italic = subfamily_str.include?('italic') || subfamily_str.include?('oblique')
      end
      css_style = is_italic ? 'italic' : 'normal'

      Fonts::FontInfo.new(css_family, css_weight, css_style, css_width || '')
    end

    def add_fonts_from_layout(layout_file)
      @font_map ||= Fonts.installed.dup
      layout_file.sorted_id_list.each do |id|
        go = layout_file.find_graphic_object_by_id(id)
        font = go[GOA_FONT_TYP]
        if font == "from_file"
          font_path = go.layout_file.expand_path(go[GOA_FONT_FILE])

          @font_map[font_path] ||= begin
            PangoCairo::FontMap.default.add_font_file(font_path)
            fontinfo_from_file(font_path)
          end
        end
      end
    end

    def font_map
      @font_map
    end
    def pango_font_map
      PangoCairo::FontMap.default
    end

    def flip_flop_mirrors(svg, tra, layout_file, preview, page)
      flip = true if page % 2 == 0 && layout_file.get_attr_value(S_FRONT_FLIP) == S_TRUE
      flop = true if page % 2 == 0 && layout_file.get_attr_value(S_FRONT_FLOP) == S_TRUE
      flip = true if page % 2 != 0 && layout_file.get_attr_value(S_BACK_FLIP) == S_TRUE
      flop = true if page % 2 != 0 && layout_file.get_attr_value(S_BACK_FLOP) == S_TRUE

      return yield if (!flip && !flop) || preview

      width = layout_file.get_attr_value(S_WIDTH).to_f
      height = layout_file.get_attr_value(S_HEIGHT).to_f
      image_width = mm(width_with_margins(width)).round-1
      image_height = mm(height_with_margins(height)).round-1

      svg.g(transform: "translate(#{tra.x}, #{tra.y}) scale(#{flip ? -1.0 : 1.0} #{flop ? -1.0 : 1.0}) translate(#{flip ? -image_width : 0} #{flop ? -image_height : 0}) translate(#{-tra.x}, #{-tra.y})") do
        return yield
      end
    end

    def draw(drawing, transform, layout_file, preview, selected_object_ids, row, page_nr, layers: [0])
      add_fonts_from_layout(layout_file)

      flip_flop_mirrors(drawing, transform, layout_file, preview, page_nr) do
        barcode_dpi = layout_file.get_attr_value(S_BARCODE_DPI).to_f
        rect_list = ObjRectangeList.new

        width = layout_file.get_attr_value(S_WIDTH).to_f
        height = layout_file.get_attr_value(S_HEIGHT).to_f
        if preview
          # todo -0.5 to make the right and bottom borders visible, but now the card is placed asymmetrically on the rectangle
          # drawing.fill("none")
          # drawing.stroke("black")
          drawing.rect(x: transform.x, y: transform.y, width: mm(width_with_margins(width)).round-1, height: mm(height_with_margins(height)).round-1, fill: "white", stroke: "black", "stroke-width": 1)
          # drawing.rectangle(transform.x, transform.y, cpos.x, cpos.y)
          # canvas.rect(mm(width_with_margins(width - 0.5)), mm(height_with_margins(height - 0.5))).styles(fill: "none", stroke: "black")
        end

        tra = transform.translate(mm(card_margin_left).round, mm(card_margin_top).round)
        # Fill card background for preview
        rx = mm(3).round
        if preview
          # drawing.fill("lightgray")
          # drawing.stroke("none")
          drawing.rect(x: tra.x, y: tra.y, width: mm(width).round, height: mm(height).round, fill: "lightgray", rx: , stroke: "blue", "stroke-width": 1)
          # drawing = drawing.draw_rect([200,200,200], tra.x, tra.y, cpos.x-tra.x, cpos.y-tra.y, fill: true)
          # drawing.roundrectangle(tra.x, tra.y, cpos.x, cpos.y, rx, rx)
          # canvas1.rect(mm(width), mm(height)).round(rx).styles(fill: "lightgray", stroke: "none")
        end
        # draw the graphic elements

        # text objects
        sorted_id_list = layout_file.sorted_id_list
        sorted_id_list.each do |id|
          go = layout_file.find_graphic_object_by_id(id)
          # draw only the objects that belong to this page
          if go[GOA_PAGE_NR].to_i == page_nr && (layers == :all || layers.include?(go[GOA_LAYER].to_i))

            # determine the general attributes
            x = DataMan.replace_variables(go[GOA_X], row).to_f
            y = DataMan.replace_variables(go[GOA_Y], row).to_f
            gos_width = DataMan.replace_variables(go[GOA_WIDTH].to_s, row)
            go_width = gos_width.to_f unless gos_width.to_s.empty?
            gos_height = DataMan.replace_variables(go[GOA_HEIGHT].to_s, row)
            go_height = gos_height.to_f unless gos_height.empty?
            rotation = DataMan.replace_variables(go[GOA_ROTATION], row).to_f
            typ = go[GOA_TYP]

            if go[GOA_DATA]
              data = DataMan.replace_variables(go[GOA_DATA_FROM_SAMPLE] == S_TRUE || !row || (row.keys - DataMan.meta_headers).empty? ? go[GOA_SAMPLE_DATA] : go[GOA_DATA], row)
            end

            rec = tra.translate(mm(x).round, mm(y).round).rotate(rotation)

            drawing.g transform: "rotate(#{rec.a})" do
              opos = rec.inverse

              # determine the object specific attributes
              go_dx, go_dy, go_width, go_height = if typ == TEXTOBJECT
                draw_textobject(drawing, opos, go, go_width, go_height, data)
              elsif typ == PICTUREOBJECT
                draw_pictureobject(drawing, opos, go, go_width, go_height, data)
              elsif typ == BARCODEOBJECT
                data = data.gsub(/\\x([0-9a-f][0-9a-f])/i) { [$1.hex].pack("C") }
                draw_barcode(drawing, opos, go, go_width, go_height, data, barcode_dpi)
              elsif typ == BOXOBJECT
                draw_boxobject(drawing, opos, go, go_width, go_height)
              elsif typ == EMBEDOBJECT
                draw_embedobject(drawing, opos, go, go_width, go_height, data, row ? row["row_number"] : "1", barcode_dpi)
              end

              if go_width && go_height
                opos = opos.translate(mm(go_dx), mm(go_dy))
                rec = rec.translate(mm(go_dx), mm(go_dy))
                rec2 = rec.translate(mm(go_width), 0)
                rec3 = rec.translate(mm(go_width), mm(go_height))
                rec4 = rec.translate(0, mm(go_height))
                orec = ObjRectangle.new(rec.vector2d, rec2.vector2d, rec3.vector2d, rec4.vector2d, id)
                rect_list.add(orec)

                # Draw a red bounding box around the object in preview
                if preview && selected_object_ids.include?(id)
                  drawing.rect(x: opos.x, y: opos.y, width: [mm(go_width), 0.5].max, height: [mm(go_height), 0.5].max, fill: "none", stroke: "red", "stroke-width": 1)
                end
              end
            end
          end
        rescue => err
          raise err, "#{go[GOA_NAME] if go}: #{err}"
        end

        if preview
          # paint magstripe for preview
          if page_nr == 1 && layout_file.get_attr_value(S_MAGSTRIPE) == S_TRUE
            rs_rect = tra.translate(mm(0), mm(4))
            drawing.rect(x: rs_rect.x, y: rs_rect.y, width: mm(width).round, height: mm(12.5).round, fill: "black", stroke: "none", opacity: 0.5)

            ms_obj = layout_file.magstripe_object
            (1..3).each do |spurnr|
              spur_data = ms_obj["ms_spur" + spurnr.to_s]
              spurpos = rs_rect.translate(mm(3), mm((3.5 * spurnr) + 0.5))
              drawing.text_("Mag #{spurnr}: #{spur_data}",
                            x: spurpos.x, y: spurpos.y,
                            "font-family": "Courier-New Bold Mono",
                            "font-size": pt(10),
                            fill: "white")
            end
          end
          # paint contactless chip for preview
          if page_nr == 0 && layout_file.get_attr_value(S_CONTACTLESS) == S_TRUE
            clpa = tra.translate(mm(3), mm(3))
            drawing.rect(x: clpa.x, y: clpa.y, width: mm(5), height: mm(5), rx: mm(0.5), fill: "gray", stroke: "none", opacity: 0.5)
            clpa = tra.translate(mm(4), mm(4))
            drawing.rect(x: clpa.x, y: clpa.y, width: mm(75), height: mm(45), rx: mm(3), fill: "none", stroke: "gray", stroke_opacity: 0.5)

            clpa = tra.translate(mm(5), mm(5))
            drawing.rect(x: clpa.x, y: clpa.y, width: mm(73), height: mm(43), rx: mm(3), fill: "none", stroke: "gray", stroke_opacity: 0.5)

            clpa = tra.translate(mm(6), mm(6))
            drawing.rect(x: clpa.x, y: clpa.y, width: mm(71), height: mm(41), rx: mm(3), fill: "none", stroke: "gray", stroke_opacity: 0.5)
          end
          # paint contact chip for preview
          if page_nr == 0 && layout_file.get_attr_value(S_CONTACT) == S_TRUE
            clpa = tra.translate(mm(8), mm(18))
            drawing.rect(x: clpa.x, y: clpa.y, width: mm(13), height: mm(12), rx: mm(2), fill: "yellow", stroke: "gray")
          end
        end

        rect_list
      end
    end

    TextAttrSection = Data.define(:pango_attr, :svg_attrs, :text)

    def draw_textobject(drawing, tra, go, go_width, go_height, data)
      just = go[GOA_JUSTIFICATION]
      if just == S_JUST_RIGHT
        pjust = Pango::Alignment::RIGHT
      elsif just == S_JUST_MID
        pjust = Pango::Alignment::CENTER
      else
        pjust = Pango::Alignment::LEFT
      end
      just_block = go[GOA_JUSTIFICATION_BLOCK] == "true"
      line_spacing = go[GOA_LINE_SPACING]

      if data && !data.empty?
        context  = pango_font_map.create_context
        context.resolution = dpi
        context.round_glyph_positions = false

        layout = Pango::Layout.new(context)
        layout.width = mm(go_width) * Pango::SCALE if go_width
        layout.height = mm(go_height) * Pango::SCALE if go_height
        layout.wrap = Pango::WrapMode::WORD_CHAR
        layout.justify = just_block
        layout.alignment = pjust
        layout.line_spacing = line_spacing.to_f unless line_spacing.to_s.empty?
        layout.ellipsize = Pango::EllipsizeMode::END if go_width && go_height

        # All text sections with different font
        sections = []
        print_text = +""
        go_style = go

        section_start = print_text.bytesize
        data.scan(/\{#(\w*)\}|\z/) do
          match_data = Regexp.last_match
          break if section_start > data.bytesize

          section_text = data.byteslice(section_start ... match_data.bytebegin(0))
          if section_text && !section_text.empty?
            font = go_style[GOA_FONT_TYP]
            if font == "from_file"
              font = go_style.layout_file.expand_path(go_style[GOA_FONT_FILE])
            end
            fontsize = go_style[GOA_FONT_HEIGHT].to_f
            font_color = "#" + go_style[GOA_FONT_COLOR]
            font_info = get_font_info(font, go_style)
            pango_font = get_pango_font(font_info, pt(fontsize))

            attr_font = Pango::AttrFontDesc.new(pango_font)
            attr_font.start_index = print_text.bytesize
            print_text << section_text
            attr_font.end_index = print_text.bytesize # exclusive end index!

            svg_attrs = {
              'fill': font_color,
              'font-size': pt(fontsize),
              'font-family': font_info.font_family,
              'font-weight': font_info.font_weight,
              'font-style': font_info.font_style,
              'font-stretch': font_info.font_stretch,
            }

            sections << TextAttrSection.new(attr_font, svg_attrs, section_text)
          end

          if match_data[1]
            if match_data[1].empty?
              go_style = go
            else
              go_style = @layout_file.find_graphic_object_by_name(match_data[1])
              raise "object #{match_data[1]} not found" unless go_style
            end
            section_start = match_data.byteend(0) # no + 1 needed; byteend is already after '}'
          else
            break
          end
        end

        # Create an attribute list to handle all styles programmatically
        attr_list = Pango::AttrList.new
        sections.each do |sec|
          attr_list.insert(sec.pango_attr)
        end
        layout.attributes = attr_list
        layout.text = print_text

        new_width, new_height = layout.pixel_size.map { |px| px_to_mm(px) }

        jtx = 0.0
        if !go_width
          if just == S_JUST_RIGHT
            jtx = -new_width
          elsif just == S_JUST_MID
            jtx = -new_width / 2.0
          end
        end

        section_idx = 0
        drawing.text_('xml:space': "preserve") do
          iter = layout.iter
          loop do
            current_byte_index = iter.index
            break if current_byte_index >= print_text.bytesize

            pos = layout.index_to_pos(current_byte_index)
            line_x = pos.x.to_f / Pango::SCALE
            line_y_baseline = iter.baseline.to_f / Pango::SCALE
            run = iter.run_readonly

            while sections[section_idx + 1] &&
                  sections[section_idx + 1].pango_attr.start_index <= current_byte_index
              section_idx += 1
            end
            section = sections[section_idx]

            has_next = just_block ? iter.next_cluster : iter.next_run
            next_byte_index = has_next ? iter.index : print_text.bytesize
            cluster_text = print_text.byteslice(current_byte_index...next_byte_index)

            if cluster_text && !cluster_text.empty? && cluster_text != "\n"
              if run && (run.item.analysis.flags & Pango::ANALYSIS_FLAG_IS_ELLIPSIS != 0)
                overflow = { fill: "red" }
              end

              drawing.tspan( cluster_text,
                x: tra.x + line_x + mm(jtx),
                y: tra.y + line_y_baseline,
                **section.svg_attrs,
                **(overflow || {})
              )
            end

            break unless has_next
          end
        end

        return jtx, 0, go_width || new_width, go_height || new_height
      end
      return 0, 0, 1, 1
    end

    # Image formats which are drawn by librsvg and cairo without conversion
    NATIVE_IMAGE_TYPES = {
      "png" => "image/png",
      "jpeg" => "image/jpeg",
      "gif" => "image/gif"
    }

    # librsvg rejects larger attribute values
    MAX_SVG_ATTRIBUTE_SIZE = 10_000_000
    # Larger files exceed the above limit by their base64 encoding
    MAX_NATIVE_IMAGE_SIZE = 7_000_000

    def image_data_uri(mime_type, data)
      "data:#{mime_type};base64,#{[data].pack("m")}"
    end

    # Returns [mime_type, data, width, height] with the unchanged file content
    # or nil if the image can not be drawn natively
    def load_native_image(path, image_page)
      return if image_page != 0

      format, = GdkPixbuf::Pixbuf.get_file_info(path)
      mime_type = NATIVE_IMAGE_TYPES[format&.name]
      return unless mime_type

      # Decode the image, since librsvg silently omits broken images
      pixbuf = GdkPixbuf::Pixbuf.new(file: path)
      [mime_type, File.binread(path), pixbuf.width, pixbuf.height]
    rescue GLib::ErrorInfo
      # Let rmagick try to read the image or raise a proper error
      nil
    end

    # Returns the Poppler::Page or nil if the file is no PDF or the page can not be read
    def open_pdf_page(path, image_page)
      return unless File.binread(path, 1024).to_s.include?("%PDF-")

      require "poppler"

      document = Poppler::Document.new(path: File.expand_path(path))
      # Page 0 selects the last page, like with other formats
      image_page += document.n_pages if image_page < 0
      return unless (0...document.n_pages).cover?(image_page)

      document.get_page(image_page)
    rescue GLib::ErrorInfo
      # Let rmagick try to read the file or raise a proper error
      nil
    end

    # Draw a PDF page per poppler to a cairo surface
    #
    # The page is embedded as vector graphic if possible.
    # Returns [svg_element or data_uri, width, height] with the size in pixels
    def load_pdf_page(path, image_page)
      page = open_pdf_page(path, image_page)
      return unless page

      width, height = page.size
      [pdf_page_to_svg(page) || pdf_page_to_png(page), pt(width), pt(height)]
    end

    # SVG features which are drawn by librsvg as bitmap with only 72 dpi, when the output is a PDF file
    SVG_BITMAP_FEATURES = "descendant::*[local-name()='filter' or local-name()='mask' or @opacity or contains(@style, 'mix-blend-mode')]"

    # Returns the PDF page as SVG element or nil if it can not be drawn as vector graphic
    def pdf_page_to_svg(page)
      io = StringIO.new("".b)
      Cairo::SVGSurface.new(io, *page.size) do |surface|
        Cairo::Context.new(surface) { |context| page.render(context) }
      end
      svg = Nokogiri::XML(io.string, &:huge).root
      return if svg.at_xpath(SVG_BITMAP_FEATURES)

      # Cairo uses the same IDs in each SVG, so make them unique within our document
      @pdf_page_count = (@pdf_page_count || 0) + 1
      prefix = "pdf#{@pdf_page_count}-"
      svg.xpath("descendant-or-self::*/@*").each do |attr|
        value = attr.value
        return if value.bytesize > MAX_SVG_ATTRIBUTE_SIZE

        if attr.name == "id"
          attr.value = prefix + value
        elsif attr.name == "href" && value.start_with?("#")
          attr.value = "##{prefix}#{value[1..]}"
        elsif value.include?("url(#")
          attr.value = value.gsub("url(#", "url(##{prefix}")
        end
      end
      svg
    end

    # Returns the PDF page as PNG image in the resolution of the printer
    def pdf_page_to_png(page)
      width, height = page.size
      io = StringIO.new("".b)
      Cairo::ImageSurface.new(Cairo::FORMAT_ARGB32, pt(width).ceil, pt(height).ceil) do |surface|
        Cairo::Context.new(surface) do |context|
          context.scale(surface.width / width, surface.height / height)
          page.render(context)
        end
        surface.write_to_png(io)
      end
      image_data_uri("image/png", io.string)
    end

    # Convert other formats (TIFF, BMP, ...) and further pages of multi-page files to PNG
    def load_image_per_rmagick(path, image_page)
      require "rmagick"

      self_dpi = dpi
      go_image = Magick::ImageList.new(path) { |img|
        # use view DPI for vector-graphics (PDF)
        img.density = self_dpi
      }[image_page]
      raise "image page #{image_page + 1} not found in file #{path.inspect}" unless go_image

      # workaround: ImageMagick uses wrong colors when inserting into RVG
      if defined?(Magick::ColorSeparationMatteType)
        if [Magick::ColorSeparationType, Magick::ColorSeparationMatteType].include?(go_image.image_type)
          go_image.image_type = Magick::TrueColorMatteType
        end
      end

      pngdata = go_image.to_blob do |i|
        i.format = "PNG"
      end
      ["image/png", pngdata, go_image.columns, go_image.rows]
    end

    # Returns [svg_element or data_uri, width, height] to be embedded into the SVG document
    def load_image_for_svg(path, image_page)
      image = load_pdf_page(path, image_page)
      return image if image

      mime_type, data, width, height = load_native_image(path, image_page) if File.size(path) <= MAX_NATIVE_IMAGE_SIZE
      mime_type, data, width, height = load_image_per_rmagick(path, image_page) unless data
      [image_data_uri(mime_type, data), width, height]
    end

    def draw_pictureobject(drawing, tra, go, go_width, go_height, data)
      if data.nil? || data.empty? || (data.tr("\\", "/") =~ /\/$/)
        # no image name given -> ignore this object
      elsif (path = go.layout_file.expand_path(data)) && FileTest.file?(path)
        image_page = go[GOA_IMAGE_PAGE].to_i - 1
        if @cairo_images
          image = load_image_for_cairo(path, image_page)
          columns, rows = image.columns, image.rows
        else
          image, columns, rows = load_image_for_svg(path, image_page)
        end

        # if object size is not given, print one image pixel per device pixel
        im_width = go_width == 0 ? px_to_mm(columns.to_f) : go_width
        im_height = go_height == 0 ? px_to_mm(rows.to_f) : go_height

        aspect_ratio_img = columns.to_f / rows.to_f
        aspect_ratio_box = im_width / im_height
        if aspect_ratio_box > aspect_ratio_img
          # box is wider than image -> add space left and right
          space = im_width - aspect_ratio_img * im_height
          im_width -= space
          apos = tra.translate(mm(space / 2.0), 0.0)

        elsif aspect_ratio_box < aspect_ratio_img
          # image is wider than box -> add space top and bottom
          space = im_height - im_width / aspect_ratio_img
          im_height -= space
          apos = tra.translate(0.0, mm(space / 2.0))

        else
          apos = tra
        end

        image_attrs = {x: apos.x.round, y: apos.y.round, width: mm(im_width), height: mm(im_height)}
        if @cairo_images
          # Only a placeholder, which is replaced in CairoImages#draw_page
          drawing.image(**image_attrs, CairoImages::PLACEHOLDER => @cairo_images.size)
          @cairo_images << image
        elsif image.is_a?(String)
          drawing.image(**image_attrs, href: image)
        else
          image_attrs.each { |name, value| image[name.to_s] = value.to_s }
          drawing.parent.add_child(image)
        end
      else
        raise Printer::Base::ResourceNotFoundError, I18n.t(:image_not_found, default: "The image '%{path}' could not be found.", path: )
      end

      return 0, 0, go_width, go_height
    end

    BARCODE_ALIAS = {
      EAN13: :Eanx,
      EAN8: :Eanx
    }

    HALIGNMENT = {
      0 => :middle,
      1 => :start,
      2 => :end
    }

    def draw_barcode(drawing, tra, go, go_width, go_height, data, barcode_dpi)
      unless data.nil? || data.empty?

        barcode_typ = go[GOA_BARCODE_TYP]
        option1 = go[GOA_BARCODE_OPTION_1].to_i
        option2 = go[GOA_BARCODE_OPTION_2].to_i
        option3 = go[GOA_BARCODE_OPTION_3].to_i
        just = go[GOA_JUSTIFICATION]
        font = go[GOA_FONT_TYP]
        if font == "from_file"
          font = go.layout_file.expand_path(go[GOA_FONT_FILE])
        end
        fontsize = go[GOA_FONT_HEIGHT].to_f
        font_color = ["#", go[GOA_FONT_COLOR]].join

        font_info = get_font_info(font, go)

        begin
          barcode = Zint.const_get(BARCODE_ALIAS[barcode_typ.to_sym] || barcode_typ).new(value: data)
        rescue => e
          raise Printer::Base::InvalidBarcodeData, I18n.t(:error_generating_barcode, default: "Error generating barcode %{data}: %{e}", data: data.inspect, e: )
        else
          # TODO: bar_ratio isn't set
          # barcode.narrow_width = 1
          # barcode.wide_width = bar_ratio
          barcode.input_mode = Zint::DATA_MODE #  Zint::UNICODE_MODE | Zint::ESCAPE_MODE
          # barcode.output_options = Zint::SMALL_TEXT

          # 50 is the default x-dimension for most of the 1D barcodes:
          barcode.height = go[GOA_BARCODE_HEIGHT].to_f if go[GOA_BARCODE_HEIGHT].to_f.round(3) != 0
          barcode.show_hrt = 0 if fontsize == 0
          barcode.option_1 = option1
          barcode.option_2 = option2
          barcode.option_3 = option3
          # barcode.fontsize = fontsize # not used in zint
          # p [go_height, go_width, barcode.height]
          barcode.whitespace_width = 0
          begin
            bcvector = barcode.to_vector
          rescue Zint::ErrorInvalidData => err
            raise err, "#{err.message} Barcode text: #{data.inspect}"
          end

          %w[EAN13 EAN8].include?(barcode_typ)

          # bcvector values are always a multiple of 2 or more, but we need a multiple of 1 for to_i below.
          # So all bcvector measurements are divided by 2 or more.
          xgran = bcvector.width.round / barcode.width
          ygran = bcvector.height.round / barcode.rows
          xbars, ybars = bcvector.width / xgran, bcvector.height / ygran
          # p vector_width: bcvector.width, vector_height: bcvector.height

          optimized = (go[GOA_BARCODE_OPTIMIZED] || true).to_s == "true"
          px_width, px_height = barcode_mm_to_px(go_width, barcode_dpi), barcode_mm_to_px(go_height, barcode_dpi)
          xdim, ydim = px_width / xbars, px_height / ybars
          if optimized
            xdim = xdim.to_i
            ydim = ydim.to_i if barcode.rows > 1 # optimize y dimension only on 2D codes
          end
          go_width2, go_height2 = barcode_px_to_mm(xdim * xbars, barcode_dpi), barcode_px_to_mm(ydim * ybars, barcode_dpi)
          px_width, px_height = mm(go_width2), mm(go_height2)
          xdim = px_width / xbars / xgran
          ydim = px_height / ybars / ygran

          if just == S_JUST_RIGHT
            apos = tra.translate(mm(go_width - go_width2), 0.0)
          elsif just == S_JUST_MID
            apos = tra.translate(mm(go_width - go_width2) / 2.0, 0.0)
          else
            apos = tra
          end

          pathd = +""
          bcvector.each_rectangle do |bar|
            # p [bar.x, bar.y, bar.width, bar.height]
            # p [xdim*bar.width, ydim*bar.height, xdim*bar.x, ydim*bar.y]
            x = apos.x + xdim * bar.x
            y = apos.y + ydim * bar.y
            # drawing.rect(x: x, y: y, width: xdim * bar.width, height: ydim * bar.height, fill: font_color, stroke: "none")
            w = xdim * bar.width
            h = ydim * bar.height
            pathd << "M#{x} #{y}h#{w}v#{h}h-#{w}Z"
          end
          drawing.path(d: pathd, stroke: "none", fill: font_color)
          bcvector.each_string do |str|
            drawing.text_(str.text, x: apos.x + xdim * str.x, y: apos.y + ydim * str.y,
                          'text-anchor': HALIGNMENT[str.halign],
                          fill: font_color,
                          'font-size': pt(fontsize),
                          'font-family': font_info.font_family,
                          'font-weight': font_info.font_weight,
                          'font-style': font_info.font_style,
                          'font-stretch': font_info.font_stretch,
                          'xml:space': "preserve")
          end
        end
      end
      return 0, 0, go_width, go_height
    end

    def barcode_mm_to_px(l, barcode_dpi)
      barcode_dpi / 25.4 * l
    end

    def barcode_px_to_mm(l, barcode_dpi)
      l / barcode_dpi * 25.4
    end

    def draw_boxobject(drawing, tra, go, go_width, go_height)
      corner_radius = go[GOA_CORNER_RADIUS].to_f
      fill_color = go[GOA_FILL_COLOR]
      border_color = go[GOA_BORDER_COLOR]
      border_width = go[GOA_BORDER_WIDTH].to_f

      drawing.rect(
        fill: "#" + fill_color,
        stroke: "#" + border_color,
        "stroke-width": mm(border_width).round,
        x: tra.x, y: tra.y, width: mm(go_width).round, height: mm(go_height).round,
        rx: mm(corner_radius), ry: mm(corner_radius))

      return 0, 0, go_width, go_height
    end

    def draw_embedobject(drawing, tra, go, go_width, go_height, data, row_number, barcode_dpi)
      # Attention: keep this in sync with LayoutFile#count_pages

      if data.nil? || data.empty? || (data.tr("\\", "/") =~ /\/$/)
        # no layout given -> ignore this object
      elsif (path = go.layout_file.expand_path(data)) && FileTest.file?(path)
        layout_file = LayoutFile.load_from_xml(path, go.layout_file.xpath_changes)

        barcode_dpi2 = layout_file.get_attr_value(S_BARCODE_DPI).to_f
        unless ((barcode_dpi - 0.01)..(barcode_dpi + 0.01)) === barcode_dpi2
          raise Printer::Base::DpiDoesntMatch, I18n.t(:embedded_object_dpi_differs, default: "The barcode DPI in the preview (%{document_dpi}) and %{obj} (%{embedded_obj_dpi}) are different.\nPlease adjust the DPI and recheck the barcodes!\n", document_dpi: format("%0.1f", barcode_dpi), obj: go[GOA_NAME].inspect, embedded_obj_dpi: format("%0.1f", barcode_dpi2))
        end

        obj_w = layout_file.get_attr_value(S_WIDTH).to_f
        obj_h = layout_file.get_attr_value(S_HEIGHT).to_f

        num_w = (go_width / obj_w).round
        num_h = (go_height / obj_h).round
        num_up = num_h * num_w

        dataman = layout_file.build_dataman_instance
        row_num = row_number.to_i - 1

        page_nr = 0
        num_w.times do |idx_w|
          num_h.times do |idx_h|
            if row_num >= 0
              row = dataman.row(row_num * num_up + idx_h * num_w + idx_w)
              if row
                elpos = tra.translate(mm(idx_w * obj_w).round, mm(idx_h * obj_h).round)
                draw(drawing, elpos, layout_file, false, false, row, page_nr, layers: [0])
              end
            end
          end
        end
      else
        raise Printer::Base::ResourceNotFoundError, I18n.t(:embedded_object_not_found, default: "The layout '%{path}' could not be found.\n", path: )
      end
      return 0, 0, go_width, go_height
    end

    def get_font_info(font, obj)
      raise "add_fonts_from_layout wasn't called" unless font_map
      font_info = font_map[font]
      unless font_info
        raise Printer::Base::ResourceNotFoundError, I18n.t(:font_not_found, default: "The font '%{font}' in object %{obj} could not be found.", font:, obj: obj[GOA_NAME].inspect )
      end
      font_info
    end

    def get_pango_font(font_info, font_size)
      desc = Pango::FontDescription.new

      # 1. Family
      desc.family = font_info.font_family
      # 2. Size (Convert pixels/raw user units to Pango absolute size units)
      desc.absolute_size = font_size.to_f * Pango::SCALE
      # 3. Weight
      weight_str = font_info.font_weight.to_s.strip.downcase
      desc.weight = case weight_str
                    when '100', 'thin'          then Pango::Weight::THIN
                    when '200', 'ultralight'    then Pango::Weight::ULTRALIGHT
                    when '300', 'light'         then Pango::Weight::LIGHT
                    when '400', 'normal'        then Pango::Weight::NORMAL
                    when '500', 'medium'        then Pango::Weight::MEDIUM
                    when '600', 'semibold'      then Pango::Weight::SEMIBOLD
                    when '700', 'bold'          then Pango::Weight::BOLD
                    when '800', 'ultrabold'     then Pango::Weight::ULTRABOLD
                    when '900', 'heavy'         then Pango::Weight::HEAVY
                    when /\A\d+\z/              then weight_str.to_i
                    else                             Pango::Weight::NORMAL
                    end
      # 4. Style
      style_str = font_info.font_style.to_s.strip.downcase
      desc.style = case style_str
                  when 'italic'  then Pango::Style::ITALIC
                  when 'oblique' then Pango::Style::OBLIQUE
                  else                Pango::Style::NORMAL
                  end
      # 5. Stretch
      stretch_str = font_info.font_stretch.to_s.strip.downcase.gsub('-', '_')
      desc.stretch = case stretch_str
                    when 'ultra_condensed' then Pango::Stretch::ULTRA_CONDENSED
                    when 'extra_condensed' then Pango::Stretch::EXTRA_CONDENSED
                    when 'condensed'       then Pango::Stretch::CONDENSED
                    when 'semi_condensed'  then Pango::Stretch::SEMI_CONDENSED
                    when 'semi_expanded'   then Pango::Stretch::SEMI_EXPANDED
                    when 'expanded'        then Pango::Stretch::EXPANDED
                    when 'extra_expanded'  then Pango::Stretch::EXTRA_EXPANDED
                    when 'ultra_expanded'  then Pango::Stretch::ULTRA_EXPANDED
                    else                        Pango::Stretch::NORMAL
                    end

      desc
    end
  end
  end
end
