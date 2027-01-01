require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "gdk_pixbuf2"

# Text can use the style of another object per {#name}
class TextStyleTest < Minitest::Test
  include Mcc2

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Create a layout with black text, which uses the given color per style
  def create_layout(filename = "test.mcc2", color: "ff0000", attrs: {})
    lf = LayoutFile.create_xml(File.join(@dir, filename))
    {S_WIDTH => 80, S_HEIGHT => 50, S_BARCODE_DPI => 300, **attrs}.each { |k, v| lf.set_attr_value(k, v) }
    style = lf.add_object(TEXTOBJECT)
    style[GOA_NAME] = "mystyle"
    style[GOA_FONT_COLOR] = color
    style[GOA_SAMPLE_DATA] = ""
    text = lf.add_object(TEXTOBJECT)
    text[GOA_FONT_COLOR] = "000000"
    text[GOA_FONT_HEIGHT] = 30
    text[GOA_SAMPLE_DATA] = "A{#mystyle}B"
    lf
  end

  # Print to a label printer and return the drawn page
  def print_label(klass, lf)
    printer = Printer.const_get(klass).new
    png = File.join(@dir, "page.png")
    printer.define_singleton_method(:draw_page) do |context, *args, **opts, &block|
      super(context, *args, **opts, &block)
      context.target.write_to_png(png)
    end
    printer.define_singleton_method(:open_socket) { |*| }
    printer.print_card(lf, nil)
    GdkPixbuf::Pixbuf.new(file: png)
  end

  def print_file(lf)
    png = File.join(@dir, "out.png")
    {S_PRINTERTYPE => "FilePrinter", S_FILEPRINTER_DPI => 300, S_FILEPRINTER_SAVE_AS => png}.each { |k, v| lf.set_attr_value(k, v) }
    printer = lf.build_printer_instance
    printer.print_card(lf, nil)
    printer.close
    GdkPixbuf::Pixbuf.new(file: png)
  end

  # Return the visible colors without the shades at the edges
  def colors(pixbuf)
    pixbuf.pixels.to_a.each_slice(pixbuf.rowstride).flat_map do |row|
      row.first(pixbuf.width * pixbuf.n_channels).each_slice(pixbuf.n_channels).to_a
    end.tally.filter_map { |(r, g, b, a), count| [r, g, b] if count > 100 && a != 0 } - [[255, 255, 255]]
  end

  BLACK = [0, 0, 0]
  RED = [255, 0, 0]
  BLUE = [0, 0, 255]

  def test_file_printer
    assert_equal [BLACK, RED], colors(print_file(create_layout)).sort
  end

  {"PrinterCab" => S_CABPRINTER_DPI, "PrinterEpl" => S_EPLPRINTER_DPI, "PrinterTTP34x" => S_TTP34XPRINTER_DPI}.each do |klass, dpi|
    define_method("test_#{klass}") do
      assert_equal [BLACK, RED], colors(print_label(klass, create_layout(attrs: {dpi => 300}))).sort
    end
  end

  def test_cx320_direct
    begin
      printer = Printer::PrinterCx320Direct.new
    rescue LoadError
      skip "libcx320 is not available"
    end
    printer.dpi = 300
    planes = printer.generate_image_planes(create_layout, nil, 0, [0], 0, 0)
    dots = planes.values_at(:C, :M, :Y).map { |data| data.count("\xFF".b) }
    # Red consists of magenta and yellow, black consists of all three colors
    assert_operator dots[0], :>, 100
    assert_operator dots[1], :>, dots[0] + 100
    assert_equal dots[1], dots[2]
  end

  def test_embedded_layout_uses_own_style
    embedded = create_layout("embedded.mcc2", color: "0000ff")
    embedded.save
    lf = create_layout(attrs: {S_HEIGHT => 100})
    go = lf.add_object(EMBEDOBJECT)
    {GOA_Y => 50, GOA_WIDTH => 80, GOA_HEIGHT => 50, GOA_SAMPLE_DATA => File.join(@dir, "embedded.mcc2")}.each { |k, v| go[k] = v }
    assert_equal [BLACK, BLUE, RED], colors(print_file(lf)).sort
  end
end
