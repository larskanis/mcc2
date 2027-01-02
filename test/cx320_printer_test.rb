require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"

class Cx320PrinterTest < Minitest::Test
  include Mcc2

  SIZE = [1036, 664]

  def setup
    @dir = Dir.mktmpdir
    begin
      @printer = Printer::PrinterCx320Direct.new
    rescue LoadError
      skip "libcx320 is not available"
    end
    @printer.dpi = 300
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Create a layout with a box of 10x10 mm in the upper left corner
  def create_layout(color, layer)
    lf = LayoutFile.create_xml(File.join(@dir, "test.mcc2"))
    go = lf.add_object(BOXOBJECT)
    {GOA_X => 0, GOA_Y => 0, GOA_WIDTH => 10, GOA_HEIGHT => 10, GOA_CORNER_RADIUS => 0,
     GOA_FILL_COLOR => color, GOA_BORDER_WIDTH => 0, GOA_LAYER => layer}.each { |k, v| go[k] = v }
    lf
  end

  # Return the values inside and outside of the box
  def values(data)
    assert_equal SIZE.inject(:*), data.bytesize
    [data.getbyte(50 * SIZE[0] + 50), data.getbyte(50 * SIZE[0] + 300)]
  end

  def test_color_planes
    planes = @printer.generate_image_planes(create_layout("ff8000", 0), nil, 0, [0], 0, 0)
    assert_equal({C: [0, 0], M: [127, 0], Y: [255, 0]}, planes.compact.transform_values { |data| values(data) })
  end

  def test_monochrome_planes
    {1 => :K, 2 => :UV, 3 => :PeelOff}.each do |layer, plane|
      planes = @printer.generate_image_planes(create_layout("000000", layer), nil, 0, [layer], 0, 0)
      assert_equal({plane => [255, 0]}, planes.compact.transform_values { |data| values(data) })
    end
  end
end
