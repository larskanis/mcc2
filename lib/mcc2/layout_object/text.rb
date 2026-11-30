module Mcc2
  module LayoutObject
    class Text < Graphic
      def initialize(xml_elem: nil, layout_file: nil)
        super
        @go_attributes[GOA_TYP].attr_value = TEXTOBJECT
        add_position_fields
        add_attr(@go_attributes, GOA_WIDTH, Integer, "")
        add_attr(@go_attributes, GOA_HEIGHT, Integer, "")
        add_attr(@go_attributes, GOA_DATA, String, "")
        add_attr(@go_attributes, GOA_SAMPLE_DATA, String, "Sample-Text")
        add_attr(@go_attributes, GOA_DATA_FROM_SAMPLE, String, S_TRUE)
        add_attr(@go_attributes, GOA_FONT_HEIGHT, Integer, 10)
        add_attr(@go_attributes, GOA_FONT_TYP, String, "Arial")
        add_attr(@go_attributes, GOA_FONT_COLOR, String, "000000FF")
        add_attr(@go_attributes, GOA_FONT_FILE, String, "")
        add_attr(@go_attributes, GOA_BACK_COLOR, String, "FFFFFFFF")
        add_attr(@go_attributes, GOA_JUSTIFICATION, String, S_JUST_LEFT)
        add_attr(@go_attributes, GOA_JUSTIFICATION_BLOCK, String, "false")
        add_attr(@go_attributes, GOA_LINE_SPACING, String, "1.0")
      end
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  to = Mcc2::LayoutObject::Text.new
  to.go_attributes.each { |e| p e }
end
