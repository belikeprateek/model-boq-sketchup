require 'json'
require 'fileutils'
%w[measure classify takeoff costing export].each { |f| Sketchup.require(File.join(File.dirname(__FILE__), f)) }

module ModelBOQ
  DICT = 'ModelBOQ'.freeze unless defined?(DICT)
  DIR = File.dirname(__FILE__).dup.force_encoding('UTF-8') unless defined?(DIR)

  # Rates and saved places live in the user's profile, so updates never wipe them.
  module Store
    module_function

    def path
      base = ENV['APPDATA'] ? ENV['APPDATA'].dup.force_encoding('UTF-8') : File.join(Dir.home, 'Library', 'Application Support')
      File.join(base, 'ModelBOQ', 'settings.json')
    end

    def load
      data = File.exist?(path) ? JSON.parse(File.read(path, :encoding => 'UTF-8')) : {}
      { 'places' => [], 'rates' => {} }.merge(data)
    rescue JSON::ParserError
      FileUtils.cp(path, path + '.damaged')
      { 'places' => [], 'rates' => {} }
    end

    def save(data)
      FileUtils.mkdir_p(File.dirname(path))
      tmp = path + '.tmp'
      File.open(tmp, 'w:UTF-8') { |f| f.write(JSON.pretty_generate(data)) }
      File.rename(tmp, path)
    end
  end

  class App
    attr_reader :takeoff

    def initialize(model)
      @model = model
      @items = read_data('rates.json')
      @places = read_data('locations.json')
      @store = Store.load
      @settings = Costing::DEFAULTS.merge(read_attr('settings', {}))
      @location = @model.get_attribute(DICT, 'location', 'Delhi')
      @location = 'Delhi' unless place(@location)
      @scope = 'model'
    end

    def read_data(name)
      JSON.parse(File.read(File.join(DIR, 'data', name), :encoding => 'UTF-8'))
    end

    def read_attr(name, fallback)
      raw = @model.get_attribute(DICT, name)
      raw ? JSON.parse(raw) : fallback
    rescue JSON::ParserError
      fallback
    end

    def places
      names = @store['places'].map { |p| p['name'] }
      @store['places'].map { |p| p.merge('own' => true) } + @places['locations'].reject { |p| names.include?(p['name']) }
    end

    def place(name)
      places.find { |p| p['name'] == name }
    end

    def own_rates
      @store['rates'][@location] ||= {}
    end

    def measure
      # An open group reports shifted coordinates, so close it before a full measure.
      @model.close_active while @scope == 'model' && @model.active_path
      sel = @scope == 'selection' ? @model.selection : nil
      @takeoff = Takeoff.new(@model, :visible_only => @settings['visible_only'], :selection => sel,
                                     :overrides => read_attr('types', {})).run
    end

    def payload
      measure unless @takeoff
      p = place(@location)
      recs = @takeoff.records
      @bill = Costing.bill(recs, @items['items'], @settings, p['index'], own_rates)
      @checks = Costing.checks(recs, @takeoff.skipped_hidden)
      rates = @items['items'].map do |i|
        r, src = Costing.rate_for(i, p['index'], own_rates)
        i.merge('used' => r, 'source' => src, 'own' => own_rates.key?(i['code']))
      end
      { 'model' => title, 'location' => p, 'places' => places, 'settings' => @settings, 'scope' => @scope,
        'types' => Costing::TYPES, 'bill' => @bill.reject { |k, _| k == 'sheet' }, 'elements' => Costing.elements(recs),
        'checks' => @checks, 'rates' => rates, 'rate_note' => @items['source'], 'index_note' => @places['source'],
        'objects' => recs.length }
    end

    def title
      @model.title.to_s.empty? ? 'Untitled model' : @model.title
    end

    def handle(name, data)
      case name
      when 'measure'
        @scope = data['scope'] == 'selection' && !@model.selection.empty? ? 'selection' : 'model'
        @takeoff = nil
      when 'location'
        if place(data['name'])
          @location = data['name']
          @model.set_attribute(DICT, 'location', @location)
        end
      when 'add_place' then add_place(data)
      when 'setting'
        key = data['key']
        if Costing::DEFAULTS.key?(key)
          old = Costing::DEFAULTS[key]
          @settings[key] = old.is_a?(Float) ? [data['value'].to_f, 0.0].max : data['value']
          @model.set_attribute(DICT, 'settings', JSON.generate(@settings))
          @takeoff = nil if key == 'visible_only'
        end
      when 'type'
        types = read_attr('types', {})
        data['type'].to_s.empty? ? types.delete(data['key']) : (types[data['key']] = data['type'] if Costing::TYPES.key?(data['type']))
        @model.set_attribute(DICT, 'types', JSON.generate(types))
        @takeoff = nil
      when 'rate'
        v = data['value'].to_s.delete(',').strip
        v =~ /\A\d+(\.\d+)?\z/ ? own_rates[data['code']] = v.to_f : own_rates.delete(data['code'])
        Store.save(@store)
      when 'find' then find(data['key'])
      end
    end

    def add_place(data)
      name = data['name'].to_s.strip
      idx = data['index'].to_f
      return if name.empty? || idx < 20 || idx > 500
      @store['places'].reject! { |p| p['name'] == name }
      @store['places'] << { 'name' => name, 'state' => 'Your places', 'index' => idx }
      Store.save(@store)
      handle('location', 'name' => name)
    end

    def find(key)
      hits = @takeoff.records.select { |r| r[:key] == key }.map { |r| r[:entity] }.compact.uniq.select(&:valid?)
      @model.selection.clear
      @model.selection.add(hits) unless hits.empty?
      @model.active_view.zoom(@model.selection) unless hits.empty?
    end

    def export_xlsx(path)
      payload
      p = place(@location)
      basis = "CPWD 2023 at index #{format('%g', p['index'])} (Delhi 2023 = 100), with your own rates where entered"
      Export.workbook(path, { 'model' => title, 'location' => "#{p['name']}, #{p['state']}", 'basis' => basis,
                              'contingency' => @settings['contingency'] }, @bill, @checks)
    end

    def export_rates(path)
      rows = [%w[Code Ref Description Unit Rate]]
      payload['rates'].each { |r| rows << [r['code'], r['ref'], r['desc'], r['unit'], r['used']] }
      Export.write_csv(path, rows)
    end

    # Reads Code and Rate columns. Returns how many rates changed.
    def import_rates(path)
      rows = Export.parse_csv(File.read(path, :encoding => 'UTF-8'))
      head = rows.shift.map { |h| h.strip.downcase }
      c, r = head.index('code'), head.index('rate')
      return nil unless c && r
      codes = {}
      @items['items'].each { |i| codes[i['code']] = i }
      count = 0
      rows.each do |row|
        item = codes[row[c].to_s.strip]
        val = row[r].to_s.delete(',').strip
        next unless item && val =~ /\A\d+(\.\d+)?\z/
        now, = Costing.rate_for(item, place(@location)['index'], own_rates)
        next if now && (now - val.to_f).abs < 0.005
        own_rates[item['code']] = val.to_f
        count += 1
      end
      Store.save(@store)
      count
    end
  end

  module_function

  def open_window
    model = Sketchup.active_model
    @dialog.close if @dialog && @dialog.visible?
    app = App.new(model)
    dlg = UI::HtmlDialog.new(:dialog_title => 'Model BOQ', :preferences_key => 'ModelBOQ', :width => 1100, :height => 760,
                             :min_width => 760, :min_height => 480, :resizable => true, :style => UI::HtmlDialog::STYLE_DIALOG)
    dlg.set_file(File.join(DIR, 'ui', 'index.html'))
    dlg.add_action_callback('act') do |_, name, json|
      begin
        note = nil
        data = JSON.parse(json || '{}')
        case name
        when 'export'
          path = UI.savepanel('Save bill of quantities', nil, "#{app.title} BOQ.xlsx")
          if path
            path += '.xlsx' unless path =~ /\.xlsx\z/i
            app.export_xlsx(path)
            note = "Saved #{File.basename(path)}"
          end
        when 'export_rates'
          path = UI.savepanel('Save rate list', nil, 'rates.csv')
          if path
            path += '.csv' unless path =~ /\.csv\z/i
            app.export_rates(path)
            note = "Saved #{File.basename(path)}"
          end
        when 'import_rates'
          path = UI.openpanel('Open rate list', nil, 'CSV|*.csv||')
          if path
            n = app.import_rates(path)
            note = n ? "#{n} rates updated" : 'That file needs a Code column and a Rate column.'
          end
        else
          app.handle(name, data)
        end
        push(dlg, app.payload, note) unless name == 'find'
      rescue StandardError => e
        puts "Model BOQ: #{e.class}: #{e.message}\n#{e.backtrace.first(8).join("\n")}"
        dlg.execute_script("App.fail(#{script_json(e.message)})")
      end
    end
    dlg.center
    dlg.show
    @dialog = dlg
  end

  def script_json(obj)
    JSON.generate([obj])[1..-2].gsub('</', '<\\/').gsub("\u2028", '\\u2028').gsub("\u2029", '\\u2029')
  end

  def push(dlg, payload, note)
    dlg.execute_script("App.load(#{script_json(payload)}, #{script_json(note)})")
  end

  unless file_loaded?(__FILE__)
    cmd = UI::Command.new('Model BOQ') { open_window }
    cmd.tooltip = 'Model BOQ'
    cmd.status_bar_text = 'Measure the model and make a costed bill of quantities'
    icon = File.join(DIR, 'ui', 'icon.png')
    cmd.small_icon = cmd.large_icon = icon
    UI.menu('Extensions').add_item(cmd)
    bar = UI::Toolbar.new('Model BOQ')
    bar.add_item(cmd)
    bar.restore
    file_loaded(__FILE__)
  end
end
