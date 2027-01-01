module Mcc2
  module LayoutObject
    # this class is responsible for the personalization of the chips
    class Chip
      class InvalidScriptType < RuntimeError
      end

      def initialize(xml_elem)
        @xml_elem = xml_elem
      end

      # Array of the chip parameters
      def params(row = nil)
        (1..CHIPPARAM_FIELD_COUNT).map do |i|
          param = self["#{S_PARAM}_#{i}"]
          param = DataMan.replace_variables(param, row) if row
          param
        end
      end

      def params_hash(row = nil)
        params(row).map do |param|
          key, value = param.split("=", 2)
          if key && value
            [key, value]
          else
            nil
          end
        end.compact.to_h
      end

      def [](attr)
        @xml_elem.at_xpath(attr).content
      end

      # personalizes a card
      # === Parameter
      # +xml_doc+::   the XML structure with the definitions of the card layout
      # +row+::       a record in FasterCSV format
      def pers_chip(row)
        require "chipcoding"

        p "pers_chip #{row.inspect}"
        # read the chip parameters
        params = self.params_hash(row)

        Chipcoding::Client.personalize_card( params )
      end
    end
  end
end
