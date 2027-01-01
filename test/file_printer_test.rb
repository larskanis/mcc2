require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "gdk_pixbuf2"

class FilePrinterTest < Minitest::Test
  include Mcc2

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Print a red box to a file and return the filename
  def print_file(filename)
    path = File.join(@dir, filename)
    lf = LayoutFile.create_xml(File.join(@dir, "test.mcc2"))
    {S_PRINTERTYPE => "FilePrinter", S_BARCODE_DPI => 254, S_FILEPRINTER_DPI => 254,
     S_WIDTH => 20, S_HEIGHT => 10, S_FILEPRINTER_SAVE_AS => path}.each { |k, v| lf.set_attr_value(k, v) }
    go = lf.add_object(BOXOBJECT)
    {GOA_X => 1, GOA_Y => 1, GOA_WIDTH => 8, GOA_HEIGHT => 8, GOA_FILL_COLOR => "ff0000", GOA_BORDER_WIDTH => 0}.each { |k, v| go[k] = v }
    printer = lf.build_printer_instance
    printer.print_card(lf, nil)
    printer.close
    path
  end

  def assert_pixel(expected, pixbuf, x, y)
    actual = pixbuf.pixels.to_a[y * pixbuf.rowstride + x * pixbuf.n_channels, pixbuf.n_channels]
    assert_equal expected.size, actual.size
    expected.zip(actual) { |e, a| assert_in_delta e, a, 5, "pixel #{x},#{y}: #{actual}" }
  end

  def test_formats_with_white_background
    %w[jpeg jpg JPG bmp tiff tif].each do |ext|
      pixbuf = GdkPixbuf::Pixbuf.new(file: print_file("out.#{ext}"))
      assert_equal [200, 100], [pixbuf.width, pixbuf.height], ext
      assert_pixel [255, 0, 0], pixbuf, 50, 50
      assert_pixel [255, 255, 255], pixbuf, 150, 50
    end
  end

  def test_formats_with_transparent_background
    writable = GdkPixbuf::Pixbuf.formats.select(&:writable?).map(&:name)
    (["png"] + (writable & ["webp"])).each do |ext|
      pixbuf = GdkPixbuf::Pixbuf.new(file: print_file("out.#{ext}"))
      assert_pixel [255, 0, 0, 255], pixbuf, 50, 50
      assert_equal 0, pixbuf.pixels.to_a[50 * pixbuf.rowstride + 150 * 4 + 3]
    end
  end

  def test_resolution
    # JFIF header with dots per inch
    assert_equal [1, 254, 254], File.binread(print_file("out.jpeg"), 5, 13).unpack("Cnn")
    # pixels per meter
    assert_equal [10000, 10000], File.binread(print_file("out.bmp"), 8, 38).unpack("VV")

    tiff = File.binread(print_file("out.tiff"))
    short, long = tiff.start_with?("II") ? %w[v V] : %w[n N]
    offset = tiff[4, 4].unpack1(long)
    tags = tiff[offset, 2].unpack1(short).times.to_h { |i| tiff[offset + 2 + i * 12, 12].unpack("#{short}x6#{long}") }
    [282, 283].each do |tag|
      numerator, denominator = tiff[tags[tag], 8].unpack("#{long}2")
      assert_equal 254, numerator / denominator
    end
  end

  def test_unknown_format
    ["out.xyz", "out"].each do |fname|
      err = assert_raises(Printer::Base::PrintError) { print_file(fname) }
      assert_includes err.message, "jpeg"
      refute File.exist?(File.join(@dir, fname))
    end
  end

  def test_rmagick_is_not_used
    script = 'require "mcc2"; Mcc2::Printer::FilePrinter; abort if $".grep(/rmagick/i).any?'
    assert system(RbConfig.ruby, "-W0", "-I#{File.expand_path("../lib", __dir__)}", "-e", script)
  end
end
