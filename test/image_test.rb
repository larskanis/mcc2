require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "cairo"
require "gdk_pixbuf2"
require "poppler"
require "rmagick"
require "zlib"

class ImageTest < Minitest::Test
  include Mcc2

  def setup
    @dir = Dir.mktmpdir
    # Left half red, right half blue
    surface = Cairo::ImageSurface.new(Cairo::FORMAT_RGB24, 40, 20)
    Cairo::Context.new(surface) do |cr|
      cr.set_source_rgb(1, 0, 0)
      cr.rectangle(0, 0, 20, 20)
      cr.fill
      cr.set_source_rgb(0, 0, 1)
      cr.rectangle(20, 0, 20, 20)
      cr.fill
    end
    @png = File.join(@dir, "image.png")
    surface.write_to_png(@png)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def convert(type)
    File.join(@dir, "image.#{type}").tap do |fname|
      GdkPixbuf::Pixbuf.new(file: @png).save(type, filename: fname)
    end
  end

  # Create a PDF file with two pages, where the second one has swapped colors. Page size is 40x20 pt.
  def create_pdf
    File.join(@dir, "image.pdf").tap do |fname|
      Cairo::PDFSurface.new(fname, 40, 20) do |surface|
        Cairo::Context.new(surface) do |cr|
          [[[1, 0, 0], [0, 0, 1]], [[0, 0, 1], [1, 0, 0]]].each do |colors|
            colors.each_with_index do |color, i|
              cr.set_source_rgb(*color)
              cr.rectangle(i * 20, 0, 20, 20)
              cr.fill
            end
            # White text in the upper left corner
            cr.set_source_rgb(1, 1, 1)
            cr.set_font_size(4)
            cr.move_to(1, 5)
            cr.show_text("Text")
            cr.show_page
          end
        end
      end
    end
  end

  # Print the image to a PNG file and return it as pixbuf
  def print_image(image, **opts)
    print_images([{image: image, **opts}])
    GdkPixbuf::Pixbuf.new(file: File.join(@dir, "out.png"))
  end

  def print_images(images, filename: "out.png")
    lf = LayoutFile.create_xml(File.join(@dir, "test.mcc2"))
    lf.set_attr_value(S_PRINTERTYPE, "FilePrinter")
    lf.set_attr_value(S_BARCODE_DPI, 254)
    lf.set_attr_value(S_FILEPRINTER_DPI, 254)
    lf.set_attr_value(S_FILEPRINTER_SAVE_AS, File.join(@dir, filename))
    images.each do |opts|
      opts = {x: 0, y: 0, width: 20, height: 10, page: 1, **opts}
      go = lf.add_object(PICTUREOBJECT)
      {GOA_X => opts[:x], GOA_Y => opts[:y], GOA_WIDTH => opts[:width], GOA_HEIGHT => opts[:height],
       GOA_IMAGE_PAGE => opts[:page], GOA_SAMPLE_DATA => opts[:image]}.each { |k, v| go[k] = v }
    end
    printer = lf.build_printer_instance
    printer.print_card(lf, nil)
    printer.close
  end

  def assert_pixel(expected, pixbuf, x, y)
    actual = pixbuf.pixels.to_a[y * pixbuf.rowstride + x * pixbuf.n_channels, expected.size]
    expected.zip(actual) { |e, a| assert_in_delta e, a, 5, "pixel #{x},#{y}: #{actual}" }
  end

  def assert_image(pixbuf, width, height)
    assert_pixel [255, 0, 0, 255], pixbuf, width / 4, height / 2
    assert_pixel [0, 0, 255, 255], pixbuf, width * 3 / 4, height / 2
    assert_pixel [0, 0, 0, 0], pixbuf, width + 3, height / 2
    assert_pixel [0, 0, 0, 0], pixbuf, width / 2, height + 3
  end

  def test_png
    assert_image print_image(@png), 200, 100
  end

  def test_jpeg
    assert_image print_image(convert("jpeg")), 200, 100
  end

  def test_format_is_detected_by_content
    fname = File.join(@dir, "image.dat")
    FileUtils.cp(convert("jpeg"), fname)
    assert_image print_image(fname), 200, 100
  end

  def test_image_without_size
    assert_image print_image(@png, width: 0, height: 0), 40, 20
  end

  def test_pdf
    assert_image print_image(create_pdf), 200, 100
  end

  def test_pdf_without_size
    # 254 dpi
    assert_image print_image(create_pdf, width: 0, height: 0), 141, 70
  end

  def test_pdf_pages
    pdf = create_pdf
    # Page 0 is the last one
    [2, 0].each do |page|
      out = print_image(pdf, page: page)
      assert_pixel [0, 0, 255, 255], out, 50, 80
      assert_pixel [255, 0, 0, 255], out, 150, 80
    end
    err = assert_raises(Printer::Base::PrintError) { print_image(pdf, page: 3) }
    assert_includes err.message, "Page 3"
  end

  def test_pdf_is_embedded_as_vector_graphic
    pdf = create_pdf
    print_images([{image: pdf}, {image: pdf, y: 20, page: 2}], filename: "out.svg")
    svg = Nokogiri::XML(File.read(File.join(@dir, "out.svg")))
    assert_empty svg.xpath("//*[local-name()='image']")
    refute_empty svg.xpath("//*[local-name()='path']")
  end

  def test_pdf_with_transparency
    fname = File.join(@dir, "image.pdf")
    Cairo::PDFSurface.new(fname, 40, 20) do |surface|
      Cairo::Context.new(surface) do |cr|
        cr.set_source_rgb(1, 0, 0)
        cr.rectangle(0, 0, 20, 20)
        cr.fill
        cr.push_group
        cr.set_source_rgb(0, 0, 1)
        cr.rectangle(20, 0, 20, 20)
        cr.fill
        cr.pop_group_to_source
        cr.paint(0.5)
      end
    end
    out = print_image(fname)
    assert_pixel [255, 0, 0, 255], out, 50, 50
    assert_pixel [0, 0, 255, 128], out, 150, 50
  end

  def test_broken_pdf
    fname = File.join(@dir, "broken.pdf")
    File.write(fname, "%PDF-1.7\nbroken")
    err = assert_raises(Printer::Base::PrintError) { print_image(fname) }
    assert_includes err.message, fname
  end

  SVG_CONTENT = '<rect width="20" height="20" fill="red"/><rect x="20" width="20" height="20" fill="blue"/>'

  def write_svg(attrs, content = SVG_CONTENT, filename: "image.svg")
    File.join(@dir, filename).tap do |fname|
      File.write(fname, %(<?xml version="1.0"?>\n<!-- comment -->\n<svg xmlns="http://www.w3.org/2000/svg" #{attrs}>#{content}</svg>))
    end
  end

  def test_svg_sizes
    ['width="40" height="20"', 'width="40mm" height="20mm" viewBox="0 0 40 20"', 'viewBox="0 0 40 20"',
     'width="100%" height="100%" viewBox="0 0 40 20"', ""].each do |attrs|
      assert_image print_image(write_svg(attrs)), 200, 100
    end
  end

  def test_svg_with_offset_and_without_size
    # The extents are 40x20 including the empty space in the upper left corner
    svg = write_svg("", '<rect x="10" y="10" width="30" height="10" fill="red"/>')
    out = print_image(svg)
    assert_pixel [0, 0, 0, 0], out, 45, 75
    assert_pixel [255, 0, 0, 255], out, 55, 55
    assert_pixel [255, 0, 0, 255], out, 195, 95
  end

  def test_svg_with_small_viewbox
    svg = write_svg('viewBox="0 0 0.4 0.2"', '<rect width="0.2" height="0.2" fill="red"/><rect x="0.2" width="0.2" height="0.2" fill="blue"/>')
    assert_image print_image(svg), 200, 100
  end

  def test_svgz
    fname = File.join(@dir, "image.svgz")
    Zlib::GzipWriter.open(fname) { |gz| gz.write(File.binread(write_svg('width="40" height="20"'))) }
    assert_image print_image(fname), 200, 100
  end

  def test_svg_without_object_size
    # 96 pixels are 1 inch, which is 254 pixels of the printer
    out = print_image(write_svg('width="96" height="48" viewBox="0 0 40 20"'), width: 0, height: 0)
    assert_image out, 254, 127
  end

  def test_svg_is_sharp
    mask = '<mask id="m"><rect width="20" height="20" fill="white"/></mask>'
    svg = write_svg('width="40" height="20"', %(#{mask}<g mask="url(#m)"><rect width="40" height="20" fill="red"/></g>))
    [write_svg('width="40" height="20"', filename: "plain.svg"), svg].each do |fname|
      out = print_image(fname, width: 80, height: 40)
      assert_pixel [255, 0, 0, 255], out, 397, 200
      assert_pixel (fname == svg ? [0, 0, 0, 0] : BLUE), out, 403, 200
    end
  end

  def test_svg_is_vector_in_pdf
    svg = write_svg('width="40" height="20"')
    print_images([{image: svg}, {image: svg, y: 20}], filename: "out.pdf")
    refute_includes File.binread(File.join(@dir, "out.pdf")), "/Subtype /Image"
  end

  def test_broken_svg
    fname = File.join(@dir, "broken.svg")
    ['<svg xmlns="http://www.w3.org/2000/svg" width="40"><rect', '<svg xmlns="http://www.w3.org/2000/svg" width="0" height="0"/>'].each do |content|
      File.write(fname, content)
      err = assert_raises(Printer::Base::PrintError) { print_image(fname) }
      assert_includes err.message, fname
    end
    assert_raises(Printer::Base::PrintError) { print_image(write_svg('width="40" height="20"'), page: 2) }
  end

  def write_per_rmagick(filename, &block)
    File.join(@dir, filename).tap do |fname|
      image = Magick::Image.read(@png).first
      image.image_type = Magick::TrueColorType
      image.write(fname, &block)
    end
  end

  def test_other_formats
    assert_image print_image(convert("bmp")), 200, 100
    assert_image print_image(write_per_rmagick("image.tif")), 200, 100
    # WebP needs an additional package on some systems
    if GdkPixbuf::Pixbuf.formats.any? { |format| format.name == "webp" }
      assert_image print_image(write_per_rmagick("image.webp") { |i| i.quality = 100 }), 200, 100
    end
  end

  def test_tiff_pages
    fname = File.join(@dir, "pages.tif")
    first = Magick::Image.read(@png).first
    first.image_type = Magick::TrueColorType
    images = Magick::ImageList.new
    images << first << first.flop
    images.write(fname)
    assert_image print_image(fname), 200, 100
    # Only the first page is supported
    assert_raises(Printer::Base::PrintError) { print_image(fname, page: 2) }
  end

  def test_missing_page
    assert_raises(Printer::Base::PrintError) { print_image(@png, page: 2) }
  end

  def test_large_png
    # Data after the end of the PNG image is ignored
    File.open(@png, "ab") { |f| f.write("\0" * 11_000_000) }
    assert_image print_image(@png), 200, 100
  end

  def test_broken_image
    File.binwrite(@png, File.binread(@png)[0, 60])
    err = assert_raises(Printer::Base::PrintError) { print_image(@png) }
    assert_includes err.message, @png
  end

  # Create a layout for PDF output with 254 dpi
  def create_layout(filename = "test.mcc2", width: 80, height: 50)
    lf = LayoutFile.create_xml(File.join(@dir, filename))
    {S_PRINTERTYPE => "FilePrinter", S_BARCODE_DPI => 254, S_FILEPRINTER_DPI => 254,
     S_WIDTH => width, S_HEIGHT => height,
     S_FILEPRINTER_SAVE_AS => File.join(@dir, "out.pdf")}.each { |k, v| lf.set_attr_value(k, v) }
    lf
  end

  def add_object(lf, typ, **attrs)
    go = lf.add_object(typ)
    attrs.each { |k, v| go[Mcc2.const_get("GOA_#{k}")] = v }
  end

  # Print the layout several times to a PDF file and return the unique images as [width, encoding]
  def print_pdf(lf, count = 1)
    printer = lf.build_printer_instance
    count.times { printer.print_card(lf, nil) }
    printer.close
    data = File.binread(File.join(@dir, "out.pdf"))
    data.scan(/<<(?:(?!>>).)*\/Subtype \/Image(?:(?!>>).)*>>/m).map do |dict|
      [dict[/\/Width (\d+)/, 1].to_i, dict[/\/Filter \/(\w+)/, 1]]
    end
  end

  # Return the page of the printed PDF file as pixbuf with 254 dpi
  def render_page(page = 0)
    png = File.join(@dir, "page.png")
    pdf_page = Poppler::Document.new(path: File.join(@dir, "out.pdf")).get_page(page)
    width, height = pdf_page.size
    surface = Cairo::ImageSurface.new(Cairo::FORMAT_ARGB32, (width / 72 * 254).round, (height / 72 * 254).round)
    Cairo::Context.new(surface) do |cr|
      cr.scale(254 / 72.0, 254 / 72.0)
      pdf_page.render(cr)
    end
    surface.write_to_png(png)
    GdkPixbuf::Pixbuf.new(file: png)
  end

  RED = [255, 0, 0, 255]
  BLUE = [0, 0, 255, 255]

  def test_pdf_output_stores_image_once
    {@png => "FlateDecode", convert("jpeg") => "DCTDecode", convert("bmp") => "FlateDecode"}.each do |image, encoding|
      lf = create_layout
      add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: image)
      add_object(lf, PICTUREOBJECT, X: 30, Y: 0, WIDTH: 40, HEIGHT: 20, SAMPLE_DATA: image)
      assert_equal [[40, encoding]], print_pdf(lf, 3), image
      assert_image render_page(2), 200, 100
    end
  end

  def test_pdf_output_stores_evicted_image_once
    lf = create_layout
    add_object(lf, PICTUREOBJECT, SAMPLE_DATA: @png)
    printer = lf.build_printer_instance
    2.times do
      printer.print_card(lf, nil)
      printer.instance_variable_get(:@cairo_image_cache).clear
    end
    printer.close
    assert_equal 1, File.binread(File.join(@dir, "out.pdf")).scan("/Subtype /Image").size
  end

  # Add EXIF data with a rotation by 90 degree
  def add_exif(jpeg)
    data = File.binread(jpeg)
    exif = "Exif\0\0MM\0*".b + [8, 1, 0x112, 3, 1, 6, 0, 0].pack("NnnnNnnN")
    File.join(@dir, "exif.jpg").tap do |fname|
      File.binwrite(fname, data[0, 2] + "\xFF\xE1".b + [exif.bytesize + 2].pack("n") + exif + data[2..])
      assert_equal "6", GdkPixbuf::Pixbuf.new(file: fname).get_option("orientation")
    end
  end

  def svg_images(filename = "out.svg")
    File.read(File.join(@dir, filename)).scan(/href="data:([^;]+);base64,([^"]+)"/).map { |type, data| [type, data.unpack1("m")] }
  end

  def render_svg(filename = "out.svg")
    png = File.join(@dir, "svg.png")
    Cairo::ImageSurface.new(Cairo::FORMAT_ARGB32, 800, 500) do |surface|
      Cairo::Context.new(surface) { |cr| cr.render_rsvg_handle(RSVG::Handle.new(path: File.join(@dir, filename))) }
      surface.write_to_png(png)
    end
    GdkPixbuf::Pixbuf.new(file: png)
  end

  def test_svg_output
    jpeg = convert("jpeg")
    {@png => "image/png", jpeg => "image/jpeg", add_exif(jpeg) => "image/jpeg"}.each do |image, type|
      print_images([{image: image}, {image: image, y: 20}], filename: "out.svg")
      assert_equal [type], svg_images.map(&:first), image
      assert_image render_svg, 200, 100
    end
  end

  def test_jpeg_metadata_is_removed
    jpeg = add_exif(convert("jpeg"))
    print_images([{image: jpeg}], filename: "out.svg")
    refute_includes svg_images[0][1], "Exif"
    print_images([{image: jpeg}], filename: "out.pdf")
    pdf = File.binread(File.join(@dir, "out.pdf"))
    assert_includes pdf, "DCTDecode"
    refute_includes pdf, "Exif"
  end

  def test_svg_output_decodes_cmyk_jpeg
    fname = File.join(@dir, "cmyk.jpg")
    image = Magick::Image.read(@png).first
    image.colorspace = Magick::CMYKColorspace
    image.write(fname)
    print_images([{image: fname}], filename: "out.svg")
    assert_equal ["image/png"], svg_images.map(&:first)
  end

  def test_pdf_output_decodes_cmyk_jpeg
    # Cairo would write inverted colors, if the JPEG data is used
    fname = File.join(@dir, "cmyk.jpg")
    image = Magick::Image.read(@png).first
    image.colorspace = Magick::CMYKColorspace
    image.write(fname)
    lf = create_layout
    add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: fname)
    refute_includes print_pdf(lf).map(&:last), "DCTDecode"
    assert_image render_page, 200, 100
  end

  def test_pdf_output_retains_text_of_pdf_images
    lf = create_layout
    add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: create_pdf)
    assert_empty print_pdf(lf, 2)
    assert_image render_page(1), 200, 100
    text = Poppler::Document.new(path: File.join(@dir, "out.pdf")).get_page(1).text
    assert_includes text, "Text"
  end

  def test_pdf_output_retains_drawing_order
    lf = create_layout
    # Each object covers the left part of the previous one
    add_object(lf, BOXOBJECT, X: 0, Y: 0, WIDTH: 40, HEIGHT: 10, FILL_COLOR: "00ff00ff", BORDER_WIDTH: 0, CORNER_RADIUS: 0)
    add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: @png)
    add_object(lf, BOXOBJECT, X: 0, Y: 0, WIDTH: 5, HEIGHT: 10, FILL_COLOR: "00ff00ff", BORDER_WIDTH: 0, CORNER_RADIUS: 0)
    print_pdf(lf)
    out = render_page
    {25 => [0, 255, 0], 75 => RED, 150 => BLUE, 300 => [0, 255, 0]}.each do |x, color|
      assert_pixel color, out, x, 50
    end
  end

  def test_pdf_output_with_rotation
    lf = create_layout
    add_object(lf, PICTUREOBJECT, X: 30, Y: 10, WIDTH: 20, HEIGHT: 10, ROTATION: 90, SAMPLE_DATA: @png)
    print_pdf(lf)
    out = render_page
    assert_pixel RED, out, 250, 150
    assert_pixel BLUE, out, 250, 250
    assert_pixel [0, 0, 0, 0], out, 350, 150
  end

  def test_pdf_output_mirrored
    lf = create_layout
    lf.set_attr_value(S_FRONT_FLIP, S_TRUE)
    add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: @png)
    print_pdf(lf)
    out = render_page
    assert_pixel BLUE, out, 650, 50
    assert_pixel RED, out, 750, 50
  end

  def test_cups_printer_stores_image_once
    lf = create_layout
    lf.set_attr_value(S_PRINTERTYPE, "LinuxCupsPrinter")
    lf.set_attr_value(S_LINUX_CUPS_DPI, 254)
    lf.set_attr_value(S_LINUX_CUPS_OPTIONS, "{}")
    lf.set_attr_value(S_DUPLEX, S_TRUE)
    # The back side is turned by default
    lf.set_attr_value(S_BACK_FLIP, S_FALSE)
    lf.set_attr_value(S_BACK_FLOP, S_FALSE)
    2.times do |page|
      add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, PAGE_NR: page, SAMPLE_DATA: @png)
    end
    print_cups(lf)
    assert_equal 1, File.binread(File.join(@dir, "out.pdf")).scan("/Subtype /Image").size
    2.times { |page| assert_image render_page(page), 200, 100 }
  end

  # Write the PDF file to out.pdf instead of sending it to CUPS
  def print_cups(lf)
    begin
      printer = lf.build_printer_instance
    rescue LoadError
      skip "CUPS is not available"
    end
    out = File.join(@dir, "out.pdf")
    cups = Object.new
    cups.define_singleton_method(:print_file) { |fname, *| FileUtils.cp(fname, out) }
    orig = Cups::Printer.method(:get_destination)
    Cups::Printer.define_singleton_method(:get_destination) { |*| cups }
    printer.print_card(lf, nil)
  ensure
    Cups::Printer.define_singleton_method(:get_destination, orig) if orig
  end

  # Create a layout with a blue box and a red picture
  def create_size_layout
    lf = create_layout(width: 85.6, height: 53.98)
    add_object(lf, BOXOBJECT, X: 40, Y: 10, WIDTH: 30, HEIGHT: 12, FILL_COLOR: "0000ff", BORDER_WIDTH: 0)
    red = File.join(@dir, "red.png")
    surface = Cairo::ImageSurface.new(Cairo::FORMAT_RGB24, 40, 20)
    Cairo::Context.new(surface) do |cr|
      cr.set_source_rgb(1, 0, 0)
      cr.paint
    end
    surface.write_to_png(red)
    add_object(lf, PICTUREOBJECT, X: 10, Y: 30, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: red)
    lf
  end

  # Check size and position of page, box and picture in mm
  def assert_physical_size
    page_size = Poppler::Document.new(path: File.join(@dir, "out.pdf")).get_page(0).size
    [85.6, 53.98].zip(page_size) { |e, a| assert_in_delta e, a / 72 * 25.4, 0.01 }

    page = render_page # has 10 pixels per mm
    pixels = page.pixels.to_a
    {[0, 0, 255] => [40, 10, 70, 22], [255, 0, 0] => [10, 30, 30, 40]}.each do |color, expected|
      xs, ys = [], []
      page.height.times do |y|
        page.width.times do |x|
          pos = y * page.rowstride + x * page.n_channels
          next unless pixels[pos, 3] == color && pixels[pos + 3] > 127
          xs << x
          ys << y
        end
      end
      refute_empty xs, color.to_s
      actual = [xs.min, ys.min, xs.max + 1, ys.max + 1].map { |v| v / 10.0 }
      expected.zip(actual) { |e, a| assert_in_delta e, a, 0.2, "#{color}: #{actual}" }
    end
  end

  def test_physical_size_of_pdf_file
    print_pdf(create_size_layout)
    assert_physical_size
  end

  def test_physical_size_of_cups_printer
    lf = create_size_layout
    lf.set_attr_value(S_PRINTERTYPE, "LinuxCupsPrinter")
    lf.set_attr_value(S_LINUX_CUPS_DPI, 254)
    lf.set_attr_value(S_LINUX_CUPS_OPTIONS, "{}")
    print_cups(lf)
    assert_physical_size
  end

  def test_physical_size_is_independent_of_librsvg_resolution
    orig = RSVG::Handle.method(:new_from_data)
    RSVG::Handle.define_singleton_method(:new_from_data) do |data|
      orig.call(data).tap { |handle| handle.set_dpi(200) }
    end
    print_pdf(create_size_layout)
    assert_physical_size
  ensure
    RSVG::Handle.define_singleton_method(:new_from_data, orig)
  end

  # Check the drawn page only, but not the conversion to the printer specific format
  def test_label_printers
    jpeg = convert("jpeg")
    {"PrinterCab" => S_CABPRINTER_DPI, "PrinterEpl" => S_EPLPRINTER_DPI, "PrinterTTP34x" => S_TTP34XPRINTER_DPI}.each do |klass, dpi|
      lf = create_layout
      lf.set_attr_value(dpi, 254)
      add_object(lf, PICTUREOBJECT, X: 0, Y: 0, WIDTH: 20, HEIGHT: 10, SAMPLE_DATA: jpeg)
      printer = Printer.const_get(klass).new
      png = File.join(@dir, "#{klass}.png")
      printer.define_singleton_method(:draw_page) do |context, *args, **opts, &block|
        super(context, *args, **opts, &block)
        context.target.write_to_png(png)
      end
      printer.define_singleton_method(:open_socket) { |*| }
      printer.print_card(lf, nil)

      out = GdkPixbuf::Pixbuf.new(file: png)
      assert_equal [800, 500], [out.width, out.height], klass
      assert_pixel [255, 0, 0], out, 50, 50
      assert_pixel [0, 0, 255], out, 150, 50
      assert_pixel [255, 255, 255], out, 250, 50
    end
  end
end
