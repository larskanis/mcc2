require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "cairo"
require "gdk_pixbuf2"
require "rmagick"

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
    rmagick = opts.delete(:rmagick) || false
    print_images([{image: image, **opts}], rmagick: rmagick)
    GdkPixbuf::Pixbuf.new(file: File.join(@dir, "out.png"))
  end

  def print_images(images, filename: "out.png", rmagick: false)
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
    used = false
    printer.define_singleton_method(:load_image_per_rmagick) do |*args|
      used = true
      super(*args)
    end
    printer.print_card(lf, nil)
    printer.close
    assert_equal rmagick, used, "use of rmagick"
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
    assert_raises(RuntimeError) { print_image(pdf, page: 3, rmagick: true) }
  end

  def test_pdf_is_embedded_as_vector_graphic
    pdf = create_pdf
    print_images([{image: pdf}, {image: pdf, y: 20, page: 2}], filename: "out.svg")
    svg = Nokogiri::XML(File.read(File.join(@dir, "out.svg")))
    assert_empty svg.xpath("//*[local-name()='image']")
    refute_empty svg.xpath("//*[local-name()='path']")
  end

  def test_pdf_with_transparency_is_embedded_in_print_resolution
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

    print_images([{image: fname}], filename: "out.svg")
    image = Nokogiri::XML(File.read(File.join(@dir, "out.svg"))).at_xpath("//*[local-name()='image']")
    # 40 pt at 254 dpi
    assert_operator image["width"].to_i, :>=, 141
  end

  def test_ids_of_several_pdfs_are_unique
    svg = nil
    printer = Printer::FilePrinter.new
    pdf = create_pdf
    ids = Array.new(2) do
      svg, = printer.load_pdf_page(pdf, 0)
      refs = svg.xpath(".//@*[local-name()='href']").map { |a| a.value.delete_prefix("#") }
      svg.xpath(".//@id").map(&:value).tap do |list|
        refute_empty refs
        assert_empty refs - list
      end
    end
    assert_empty ids[0] & ids[1]
  end

  def test_broken_pdf
    fname = File.join(@dir, "broken.pdf")
    File.write(fname, "%PDF-1.7\nbroken")
    assert_raises(Magick::ImageMagickError, RuntimeError) { print_image(fname, rmagick: true) }
  end

  def test_other_formats_use_rmagick
    assert_image print_image(convert("bmp"), rmagick: true), 200, 100
  end

  def test_missing_page
    assert_raises(RuntimeError) { print_image(@png, page: 2, rmagick: true) }
  end

  def test_large_image_uses_rmagick
    # Data after the end of the PNG image is ignored
    File.open(@png, "ab") { |f| f.write("\0" * 8_000_000) }
    assert_image print_image(@png, rmagick: true), 200, 100
  end

  def test_broken_image
    File.binwrite(@png, File.binread(@png)[0, 60])
    assert_raises(Magick::ImageMagickError) { print_image(@png, rmagick: true) }
  end
end
