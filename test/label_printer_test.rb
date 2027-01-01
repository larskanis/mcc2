require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "stringio"
require "mcc2"
require "gdk_pixbuf2"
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

  # Return the drawn page and the image sent to the printer as [width, height, bright_pixels]
  def print_label(klass, lf)
    printer = klass.new
    page = nil
    decode_png = method(:decode_png)
    printer.define_singleton_method(:draw_page) do |context, *args, **opts, &block|
      super(context, *args, **opts, &block)
      io = StringIO.new("".b)
      context.target.write_to_png(io)
      page = decode_png.call(io.string)
    end
    sent = StringIO.new("".b)
    printer.define_singleton_method(:open_socket) { |*, &block| block.call(sent) }
    printer.print_card(lf, nil)

    # Remove the length prefix of EPL and TTP and the escaping of CAB
    data = sent.string.sub(/\A\d+(\r\n|,)/n, "").gsub("\e\e".b, "\e".b)
    [page, data.start_with?("\x89PNG".b) ? decode_png(data) : decode_pcx(data)]
  end

  def decode_png(data)
    loader = GdkPixbuf::PixbufLoader.new
    loader.write(data)
    loader.close
    pixbuf = loader.pixbuf
    rows = pixbuf.pixels.to_a.each_slice(pixbuf.rowstride)
    bright = rows.flat_map do |row|
      row.first(pixbuf.width * pixbuf.n_channels).each_slice(pixbuf.n_channels).map { |r, g, b| r * 0.2126 + g * 0.7152 + b * 0.0722 >= 128 }
    end
    [pixbuf.width, pixbuf.height, bright]
  end

  def decode_pcx(data)
    assert_equal [10, 5, 1, 1, 0, 0], data.unpack("C4v2")
    width, height = data[8, 4].unpack("vv").map { |v| v + 1 }
    planes, bytes_per_row = data[65, 3].unpack("Cv")
    size = bytes_per_row * planes * height
    bytes = []
    pos = 128
    while bytes.size < size
      value = data.getbyte(pos)
      count = 1
      if value >= 0xc0
        count = value & 0x3f
        value = data.getbyte(pos += 1)
      end
      bytes.concat([value] * count)
      pos += 1
    end
    assert_equal size, bytes.size
    assert_equal 769, data.bytesize - pos

    if planes == 4
      assert_equal [255, 255, 255, 0, 0, 0], data[16, 6].bytes
      bytes.each_slice(bytes_per_row * planes) { |row| assert_equal [0], row.drop(bytes_per_row).uniq }
    else
      assert_equal 1, planes
    end
    # 1 is a dark pixel
    bright = bytes.each_slice(bytes_per_row * planes).flat_map do |row|
      row.first(bytes_per_row).pack("C*").unpack1("B#{width}").chars.map { |bit| bit == "0" }
    end
    [width, height, bright]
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
      assert_equal page[0, 2], label[0, 2], name
      expected = page[2]
      assert_includes expected, false, name unless name == "empty"
      actual = negative ? label[2].map(&:!) : label[2]
      assert expected == actual, "#{name}: #{expected.zip(actual).count { |e, a| e != a }} different pixels"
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
