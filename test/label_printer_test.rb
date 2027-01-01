require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "stringio"
require "mcc2"
require "rmagick"
require "ruby-zint"

# Compare the data sent to the label printers with the drawn page
class LabelPrinterTest < Minitest::Test
  include Mcc2

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def create_layout(attrs)
    lf = LayoutFile.create_xml(File.join(@dir, "test.mcc2"))
    {S_WIDTH => 80, S_HEIGHT => 50, S_BARCODE_DPI => 203, **attrs}.each { |k, v| lf.set_attr_value(k, v) }
    lf
  end

  # Return the drawn page and the image sent to the printer
  def print_label(klass, lf)
    printer = klass.new
    page = nil
    printer.define_singleton_method(:draw_page) do |context, *args, **opts, &block|
      super(context, *args, **opts, &block)
      io = StringIO.new("".b)
      context.target.write_to_png(io)
      page = Magick::Image.from_blob(io.string).first
    end
    sent = StringIO.new("".b)
    printer.define_singleton_method(:open_socket) { |*, &block| block.call(sent) }
    printer.print_card(lf, nil)

    # Remove the length prefix of EPL and TTP and the escaping of CAB
    data = sent.string.sub(/\A\d+(\r\n|,)/n, "").gsub("\e\e".b, "\e".b)
    [page, Magick::Image.from_blob(data).first]
  end

  # Return an array with true for each bright pixel
  def bright_pixels(image)
    image.export_pixels(0, 0, image.columns, image.rows, "I").map { |v| v > Magick::QuantumRange / 2 }
  end

  def assert_label(klass, attrs, negative: false)
    layouts = {
      "empty" => proc {},
      "text and barcode" => proc do |lf|
        lf.add_object(TEXTOBJECT)[GOA_SAMPLE_DATA] = "Label 123"
        go = lf.add_object(BARCODEOBJECT)
        go[GOA_Y] = 25
        go[GOA_SAMPLE_DATA] = "12345"
      end,
      "picture" => proc { |lf| lf.add_object(PICTUREOBJECT) }
    }
    layouts.each do |name, block|
      lf = create_layout(attrs)
      block.call(lf)
      page, label = print_label(klass, lf)
      assert_equal [page.columns, page.rows], [label.columns, label.rows], name
      expected = bright_pixels(page)
      assert_includes expected, false, name unless name == "empty"
      equal = expected.zip(bright_pixels(label)).count { |e, a| e == (a ^ negative) }
      # Allow different rounding of gray pixels at the edges
      assert_operator equal, :>, expected.size * 0.97, name
    end
  end

  def test_cab_png
    assert_label Printer::PrinterCab, {S_CABPRINTER_DPI => 203, S_CABPRINTER_PAGE_COMMANDS => "%IMAGE_DATA_PNG%"}
  end

  def test_cab_pcx
    assert_label Printer::PrinterCab, {S_CABPRINTER_DPI => 203, S_CABPRINTER_PAGE_COMMANDS => "%IMAGE_DATA_PCX%"}
  end

  def test_epl
    assert_label Printer::PrinterEpl, {S_EPLPRINTER_DPI => 203, S_EPLPRINTER_PAGE_COMMANDS => "%IMAGE_LEN_DATA_PCX%"}
  end

  def test_ttp34x
    assert_label Printer::PrinterTTP34x, {S_TTP34XPRINTER_DPI => 203, S_TTP34XPRINTER_PAGE_COMMANDS => "%IMAGE_LEN_DATA_PCX%"}, negative: true
  end
end
