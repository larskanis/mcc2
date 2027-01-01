require "cairo"
require "digest"
require "gdk_pixbuf2"
require "nokogiri"
require "rsvg2"
require "stringio"

module Mcc2
  module Printer
    # Draw images directly to a cairo surface instead of embedding them into the SVG document
    #
    # This way images are loaded only once for several pages and there's no size limit per librsvg.
    # In PDF and SVG files each image is stored only once, JPEG images are stored in their original compression
    # and PDF and SVG images retain text and vector graphics.
    module CairoImages
      # Attribute of the SVG element with the index of the image to be drawn
      PLACEHOLDER = "data-mcc2-image"

      # Number of images kept in memory to avoid loading them for each page
      MAX_CACHED_IMAGES = 10

      # columns and rows are the size in pixels, whereas width and height are in units of the surface
      CairoImage = Data.define(:surface, :width, :height, :columns, :rows)

      # librsvg rejects attribute values above 10 MB, which is exceeded by the base64 encoding of larger files
      MAX_RSVG_IMAGE_SIZE = 7_000_000

      # Size of the longer side of SVG images on the recording surface
      #
      # It determines the resolution of masks and filters, which are always drawn as bitmaps per librsvg.
      SVG_IMAGE_SIZE = 2000

      # Draw a page to the cairo context
      #
      # The page has a size of image_width x image_height pixels and is scaled to page_size, if given in points.
      # origin is the coordinate of the upper left corner.
      # The block has to draw the page to the yielded SVG builder.
      def draw_page(context, image_width, image_height, page_size: nil, origin: 0)
        @cairo_images = []
        # PDF and SVG surfaces write the JPEG data only, so that there's no need to decode the image
        @use_jpeg_data = [Cairo::PDFSurface, Cairo::SVGSurface].any? { |klass| context.target.is_a?(klass) }
        svg_data = svg_builder(viewBox: "#{origin} #{origin} #{image_width} #{image_height}") { |svg| yield svg }

        # Same as the default of preserveAspectRatio in SVG
        page_width, page_height = page_size || [image_width, image_height]
        scale = [page_width / image_width.to_f, page_height / image_height.to_f].min
        offset_x = (page_width - image_width * scale) / 2
        offset_y = (page_height - image_height * scale) / 2

        split_svg(Nokogiri::XML(svg_data, &:huge).root) do |svg, placeholder, transforms|
          context.save do
            if svg
              # Scale to the page size independent of the resolution librsvg uses for absolute units
              handle = RSVG::Handle.new_from_data(svg.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML))
              handle.render_document(context, svg_viewport(page_width, page_height))
            else
              context.translate(offset_x, offset_y)
              context.scale(scale, scale)
              context.translate(-origin, -origin)
              transforms.each { |transform| apply_svg_transform(context, transform) }
              draw_cairo_image(context, placeholder)
            end
          end
        end
      ensure
        @cairo_images = nil
      end

      # Draw a placeholder for an image returned by load_image, which is replaced in draw_page
      def draw_image(drawing, image, x, y, width, height)
        drawing.image(x: x, y: y, width: width, height: height, PLACEHOLDER => @cairo_images.size)
        @cairo_images << image
      end

      # Load a page of an image file as CairoImage
      def load_image(path, image_page)
        # Cairo stores images with equal ID only once per PDF file
        id = "#{Digest::SHA256.file(path).hexdigest}-#{image_page}-#{dpi}"
        key = [id, @use_jpeg_data]
        @cairo_image_cache ||= {}
        image = @cairo_image_cache.delete(key) || load_image_file(path, image_page)
        image.surface.set_mime_data(Cairo::MimeType::UNIQUE_ID, id)
        # Move to the end and drop the least recently used image
        @cairo_image_cache[key] = image
        @cairo_image_cache.shift if @cairo_image_cache.size > MAX_CACHED_IMAGES
        image
      end

      private

      # Split the SVG document at the image placeholders
      #
      # Yields either a SVG element with all objects up to the next image
      # or nil, the placeholder and the transformations of all its parents.
      # This retains the order in which the objects are drawn.
      def split_svg(root, &block)
        parts = [shallow_copy(root)]
        split_svg_children(root, parts, &block)
        yield_svg_part(parts, &block)
      end

      # parts is the path from the root element to the current element of the SVG to be yielded next
      def split_svg_children(node, parts, &block)
        node.children.to_a.each do |child|
          if child[PLACEHOLDER]
            yield_svg_part(parts, &block)
            yield nil, child, parts.filter_map { |part| part["transform"] }

            # Continue with empty copies of all parents
            parts.map! { |part| shallow_copy(part) }
            parts.each_cons(2) { |parent, part| parent.add_child(part) }
          elsif child.at_xpath("descendant::*[@#{PLACEHOLDER}]")
            part = shallow_copy(child)
            parts.last.add_child(part)
            parts.push(part)
            split_svg_children(child, parts, &block)
            parts.pop
          else
            parts.last.add_child(child)
          end
        end
      end

      def yield_svg_part(parts)
        # Omit if there are no objects other than empty groups
        yield parts.first if parts.first.at_xpath("descendant::*[local-name() != 'g']")
      end

      def shallow_copy(node)
        copy = node.document.create_element(node.name)
        copy.default_namespace = "http://www.w3.org/2000/svg"
        node.attribute_nodes.each { |attr| copy[attr.name] = attr.value }
        copy
      end

      # Apply the SVG transformations used by SvgDrawer
      def apply_svg_transform(context, transform)
        transform.scan(/(\w+)\(([^)]*)\)/) do |name, args|
          args = args.split(/[\s,]+/).map(&:to_f)
          case name
          when "translate" then context.translate(*args)
          when "scale" then context.scale(*args)
          when "rotate" then context.rotate(args[0] * Math::PI / 180)
          else raise "unsupported SVG transformation #{name.inspect}"
          end
        end
      end

      def draw_cairo_image(context, placeholder)
        image = @cairo_images[placeholder[PLACEHOLDER].to_i]
        context.translate(placeholder["x"].to_f, placeholder["y"].to_f)
        context.scale(placeholder["width"].to_f / image.width, placeholder["height"].to_f / image.height)
        context.set_source(image.surface, 0, 0)
        context.paint
      end

      def load_image_file(path, image_page)
        data = File.binread(path)
        # The PDF header is not necessarily at the beginning
        if data.byteslice(0, 1024).include?("%PDF-")
          load_pdf_page(path, image_page)
        elsif svg_image?(data)
          load_svg(path, image_page)
        else
          load_bitmap(path, data, image_page)
        end
      rescue GLib::ErrorInfo => err
        raise_image_not_loaded(path, err.message)
      end

      def load_pdf_page(path, image_page)
        require "poppler"

        document = Poppler::Document.new(path: File.expand_path(path))
        # Page 0 selects the last page
        image_page += document.n_pages if image_page < 0
        raise_page_not_found(path, image_page) unless (0...document.n_pages).cover?(image_page)

        page = document.get_page(image_page)
        width, height = page.size
        surface = Cairo::RecordingSurface.new(0, 0, width, height, Cairo::CONTENT_COLOR_ALPHA)
        Cairo::Context.new(surface) { |context| page.render(context) }
        CairoImage.new(surface, width, height, pt(width), pt(height))
      end

      # Is it a SVG document, optionally compressed per gzip?
      def svg_image?(data)
        data.start_with?("\x1F\x8B".b) || data.match?(/\A(\xEF\xBB\xBF)?\s*<(.*<)?(\w+:)?svg[\s>]/mn)
      end

      def load_svg(path, image_page)
        raise_page_not_found(path, image_page) if image_page > 0

        handle = RSVG::Handle.new(path: File.expand_path(path))
        handle.set_dpi(96)
        width, height = svg_size(handle)
        raise_image_not_loaded(path, "#{width}x#{height}") unless width > 0 && height > 0

        scale = SVG_IMAGE_SIZE / [width, height].max.to_f
        surface = Cairo::RecordingSurface.new(0, 0, width * scale, height * scale, Cairo::CONTENT_COLOR_ALPHA)
        Cairo::Context.new(surface) do |context|
          context.scale(scale, scale)
          handle.render_document(context, svg_viewport(width, height))
        end
        # A pixel in SVG is 1/96 inch
        CairoImage.new(surface, width * scale, height * scale, pt(width * 0.75), pt(height * 0.75))
      end

      # Returns width and height in pixels
      def svg_size(handle)
        found, width, height = handle.intrinsic_size_in_pixels
        return [width, height] if found

        # Without an absolute size use the viewBox or the extents of all objects
        *, has_viewbox, viewbox = handle.intrinsic_dimensions
        return [viewbox.width, viewbox.height] if has_viewbox

        _, ink = handle.get_geometry_for_layer(nil, svg_viewport(1000, 1000))
        [ink.x + ink.width, ink.y + ink.height]
      end

      def svg_viewport(width, height)
        Rsvg::Rectangle.new.tap do |rect|
          rect.x = rect.y = 0.0
          rect.width = width.to_f
          rect.height = height.to_f
        end
      end

      def load_bitmap(path, data, image_page)
        # gdk-pixbuf loads the first page only
        raise_page_not_found(path, image_page) if image_page > 0

        # Decode the image in any case, since librsvg silently omits broken images
        pixbuf = GdkPixbuf::Pixbuf.new(file: path)
        width, height = pixbuf.width, pixbuf.height
        surface = if data.start_with?("\x89PNG".b)
          Cairo::ImageSurface.from_png(StringIO.new(data))
        elsif @use_jpeg_data && (jpeg_data = jpeg_for_cairo(data))
          Cairo::ImageSurface.new(Cairo::FORMAT_RGB24, width, height).tap do |sf|
            sf.set_mime_data(Cairo::MimeType::JPEG, jpeg_data)
          end
        elsif data.start_with?("\xFF\xD8".b) && data.bytesize <= MAX_RSVG_IMAGE_SIZE
          # This is faster than the conversion to PNG
          decode_per_rsvg("image/jpeg", data, width, height)
        else
          Cairo::ImageSurface.from_png(StringIO.new(pixbuf.save("png", compression: "1")))
        end
        CairoImage.new(surface, width, height, width, height)
      end

      def raise_image_not_loaded(path, reason)
        raise Base::PrintError, I18n.t(:image_not_loaded, default: "The image '%{path}' could not be loaded: %{e}", path: path, e: reason)
      end

      def raise_page_not_found(path, image_page)
        raise Base::PrintError, I18n.t(:image_page_not_found, default: "Page %{page} of the image '%{path}' could not be found.", page: image_page + 1, path: path)
      end

      def decode_per_rsvg(mime_type, data, width, height)
        svg_data = svg_builder(width: width, height: height) do |svg|
          svg.image(width: width, height: height, href: "data:#{mime_type};base64,#{[data].pack("m")}")
        end
        surface = Cairo::ImageSurface.new(Cairo::FORMAT_ARGB32, width, height)
        Cairo::Context.new(surface) { |context| context.render_rsvg_handle(RSVG::Handle.new_from_data(svg_data)) }
        surface
      end

      # Returns the JPEG data to be stored in the output file or nil if the image must be decoded
      #
      # Only baseline or progressive images with 8 bit grayscale or RGB colors can be passed through.
      # CMYK images can not, since cairo ignores that their colors are usually inverted.
      #
      # EXIF and XMP metadata is removed, since it can contain private data like the GPS position.
      # Moreover web browsers would rotate the image in SVG files per EXIF orientation, which is ignored otherwise.
      def jpeg_for_cairo(data)
        return unless data.start_with?("\xFF\xD8".b)

        result = data.byteslice(0, 2)
        pos = 2
        while data.getbyte(pos) == 0xff
          marker = data.getbyte(pos + 1)
          if marker == 0xff # fill byte
            pos += 1
            next
          end
          length = data.byteslice(pos + 2, 2).unpack1("n")
          return unless length

          # Start Of Frame, but not DHT, JPG and DAC
          if (0xc0..0xcf).cover?(marker) && ![0xc4, 0xc8, 0xcc].include?(marker)
            supported = marker <= 0xc2 && data.getbyte(pos + 4) == 8 && [1, 3].include?(data.getbyte(pos + 9))
            return supported ? result << data.byteslice(pos..) : nil
          end
          result << data.byteslice(pos, 2 + length) unless marker == 0xe1 # APP1 = EXIF and XMP
          pos += 2 + length
        end
        nil
      end
    end
  end
end
