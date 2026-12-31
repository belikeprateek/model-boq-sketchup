# CSV and XLSX output, with no outside libraries.
require 'zlib'

module ModelBOQ
  module Export
    module_function

    def csv_cell(v)
      s = v.to_s
      # Stop spreadsheet programs running object names as formulas.
      s = "'" + s if v.is_a?(String) && s =~ /\A[=+\-@\t\r]/
      s =~ /[",\r\n]/ ? '"' + s.gsub('"', '""') + '"' : s
    end

    def write_csv(path, rows)
      File.open(path, 'wb') do |f|
        f.write("\xEF\xBB\xBF".b)
        rows.each { |r| f.write((r.map { |c| csv_cell(c) }.join(',') + "\r\n").encode('UTF-8').b) }
      end
    end

    def parse_csv(text)
      text = text.dup.force_encoding('UTF-8').sub(/\A\uFEFF/, '')
      rows = [[]]
      cell = ''.dup
      quoted = false
      i = 0
      chars = text.chars
      while i < chars.length
        c = chars[i]
        if quoted
          if c == '"'
            if chars[i + 1] == '"' then cell << '"'; i += 1 else quoted = false end
          else
            cell << c
          end
        elsif c == '"' then quoted = true
        elsif c == ',' then rows.last << cell; cell = ''.dup
        elsif c == "\n" then rows.last << cell; cell = ''.dup; rows << []
        elsif c != "\r" then cell << c
        end
        i += 1
      end
      rows.last << cell
      rows.reject { |r| r.all? { |x| x.strip.empty? } }
    end

    def esc(s)
      s.to_s.encode('UTF-8').gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/, '').gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
    end

    def col(n)
      s = ''
      n += 1
      while n > 0
        n, r = (n - 1).divmod(26)
        s = (65 + r).chr + s
      end
      s
    end

    # Cells: String, Numeric, nil, or {:f => formula, :v => cached value}. Styles: 0 plain, 1 bold, 2 number, 3 bold number.
    def sheet_xml(rows, widths, bold_rows)
      x = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><cols>'.dup
      widths.each_with_index { |w, i| x << "<col min=\"#{i + 1}\" max=\"#{i + 1}\" width=\"#{w}\" customWidth=\"1\"/>" }
      x << '</cols><sheetData>'
      rows.each_with_index do |r, ri|
        bold = bold_rows.include?(ri)
        x << "<row r=\"#{ri + 1}\">"
        r.each_with_index do |c, ci|
          ref = "#{col(ci)}#{ri + 1}"
          case c
          when nil then next
          when Hash then x << "<c r=\"#{ref}\" s=\"#{bold ? 3 : 2}\"><f>#{esc(c[:f])}</f><v>#{c[:v]}</v></c>"
          when Numeric then x << "<c r=\"#{ref}\" s=\"#{bold ? 3 : 2}\"><v>#{c}</v></c>"
          else x << "<c r=\"#{ref}\" s=\"#{bold ? 1 : 0}\" t=\"inlineStr\"><is><t xml:space=\"preserve\">#{esc(c)}</t></is></c>"
          end
        end
        x << '</row>'
      end
      x << '</sheetData></worksheet>'
    end

    # sheets: [[name, rows, widths, bold_row_indexes], ...]
    def write_xlsx(path, sheets)
      main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
      rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
      pkg = 'http://schemas.openxmlformats.org/package/2006'
      head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      ns = (1..sheets.length)
      files = {}
      files['[Content_Types].xml'] = head + "<Types xmlns=\"#{pkg}/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>" +
        ns.map { |i| "<Override PartName=\"/xl/worksheets/sheet#{i}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.join + '</Types>'
      files['_rels/.rels'] = head + "<Relationships xmlns=\"#{pkg}/relationships\"><Relationship Id=\"rId1\" Type=\"#{rel}/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
      files['xl/workbook.xml'] = head + "<workbook xmlns=\"#{main}\" xmlns:r=\"#{rel}\"><sheets>" +
        sheets.each_with_index.map { |s, i| "<sheet name=\"#{esc(s[0])}\" sheetId=\"#{i + 1}\" r:id=\"rId#{i + 1}\"/>" }.join + '</sheets><calcPr calcId="191029" fullCalcOnLoad="1"/></workbook>'
      files['xl/_rels/workbook.xml.rels'] = head + "<Relationships xmlns=\"#{pkg}/relationships\">" +
        ns.map { |i| "<Relationship Id=\"rId#{i}\" Type=\"#{rel}/worksheet\" Target=\"worksheets/sheet#{i}.xml\"/>" }.join +
        "<Relationship Id=\"rId#{sheets.length + 1}\" Type=\"#{rel}/styles\" Target=\"styles.xml\"/></Relationships>"
      files['xl/styles.xml'] = head + "<styleSheet xmlns=\"#{main}\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"#,##0.00\"/></numFmts><fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellStyleXfs count=\"1\"><xf/></cellStyleXfs><cellXfs count=\"4\"><xf/><xf fontId=\"1\" applyFont=\"1\"/><xf numFmtId=\"164\" applyNumberFormat=\"1\"/><xf numFmtId=\"164\" fontId=\"1\" applyNumberFormat=\"1\" applyFont=\"1\"/></cellXfs></styleSheet>"
      sheets.each_with_index { |s, i| files["xl/worksheets/sheet#{i + 1}.xml"] = sheet_xml(s[1], s[2], s[3]) }
      File.open(path, 'wb') { |f| f.write(zip(files)) }
    end

    def zip(files)
      body = ''.b
      dir = ''.b
      files.each do |name, text|
        data = text.encode('UTF-8').b
        z = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
        packed = z.deflate(data, Zlib::FINISH)
        z.close
        meta = [20, 0x0800, 8, 0, 0x21, Zlib.crc32(data), packed.bytesize, data.bytesize, name.bytesize, 0].pack('v5V3v2')
        offset = body.bytesize
        body << "PK\x03\x04".b << meta << name.b << packed
        dir << "PK\x01\x02".b << [20].pack('v') << meta << [0, 0, 0, 0, offset].pack('v3V2') << name.b
      end
      body + dir + "PK\x05\x06".b + [0, 0, files.length, files.length, dir.bytesize, body.bytesize, 0].pack('v4V2v')
    end

    def workbook(path, info, bill, checks)
      rows = [['Bill of quantities'], ['Model', info['model']], ['Location', info['location']],
              ['Rates', info['basis']], ['Date', Time.now.strftime('%d %b %Y')], [],
              ['No.', 'Ref', 'Description', 'Unit', 'Quantity', 'Rate (INR)', 'Amount (INR)', 'Basis', 'Rate source']]
      bold = [0, 6]
      n = 0
      group = nil
      bill['lines'].each do |l|
        if l['group'] != group
          group = l['group']
          bold << rows.length
          rows << [nil, nil, group]
        end
        n += 1
        r = rows.length + 1
        rows << [n.to_s, l['ref'], l['desc'], l['unit'], l['qty'], l['rate'],
                 { :f => "ROUND(E#{r}*F#{r},2)", :v => l['amount'] || 0 }, l['basis'], l['rate_source']]
      end
      last = rows.length
      bold.concat([last, last + 1, last + 2])
      rows << [nil, nil, 'Subtotal', nil, nil, nil, { :f => "SUM(G8:G#{last})", :v => bill['subtotal'] }]
      rows << [nil, nil, 'Contingency %', nil, nil, info['contingency'], { :f => "ROUND(G#{last + 1}*F#{last + 2}/100,2)", :v => bill['contingency'] }]
      rows << [nil, nil, 'Total', nil, nil, nil, { :f => "G#{last + 1}+G#{last + 2}", :v => bill['total'] }]
      rows << [nil, nil, "Lines with no rate, not in the total: #{bill['unpriced']}"] if bill['unpriced'] > 0
      mats = [%w[Material Unit Quantity]] + bill['materials'].map { |m| [m['name'], m['unit'], m['qty']] }
      mats << ['Typical coefficients. Wastage not included.']
      sheet = [['Object', 'Tag', 'Type', 'Bill item', 'Unit', 'Quantity', 'Basis']] +
              bill['sheet'].map { |m| [m['name'], m['tag'], m['type'], m['item'], m['unit'], m['qty'], m['basis']] }
      chk = [%w[Object Times Issue]] + checks.map { |c| [c['name'], c['count'], c['text']] }
      write_xlsx(path, [['BOQ', rows, [6, 10, 62, 8, 13, 14, 17, 12, 24], bold], ['Materials', mats, [28, 10, 14], [0]],
                        ['Measurements', sheet, [28, 20, 22, 60, 8, 14, 12], [0]], ['Checks', chk, [34, 10, 80], [0]]])
    end
  end
end
