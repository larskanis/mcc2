module Mcc2
  module LayoutObject
    class TextStyle < Graphic
      def initialize(xml_elem: nil, layout_file: nil)
        super
        @go_attributes[GOA_TYP].attr_value = TEXTSTYLE
        add_position_fields
        add_attr(@go_attributes, GOA_FONT_HEIGHT, Integer, 10)
        add_attr(@go_attributes, GOA_FONT_TYP, String, "Arial")
        add_attr(@go_attributes, GOA_FONT_COLOR, String, "000000FF")
        add_attr(@go_attributes, GOA_FONT_FILE, String, "")
      end
    end
  end
end
