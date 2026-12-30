require 'json'

desc <<-DESC
  Dumps start year values of every dataset ETEngine serves to a JSON Lines file, one line per
  dataset, for scenario migrations that need data they cannot calculate themselves.

  MANIFEST=path/to/dataset_values.yml lists the values to dump. The output is written next to
  it, with the same name and the .jsonl extension:

    nodes:   # energy or molecule nodes, whose demand in the calculated graph is dumped
      - industry_steel_production
    area:    # area attributes, as GQL reads them with AREA()
      - present_number_of_residences

  The graph is the one Atlas calculates for ETEngine to import: node demands and edge shares.
  What ETEngine calculates on top of it, such as emissions, costs or any gquery, is not available
  here and has to come from ETEngine itself.

  Values are as Atlas holds them: ETEngine multiplies node demands by a million when it imports
  a dataset, for example from PJ to MJ, or from kton to kg.
DESC

task dataset_dump: :environment do
  manifest_path = ENV['MANIFEST'] || abort('Please specify: MANIFEST=path/to/manifest.yml')
  manifest = YAML.safe_load_file(manifest_path) || {}

  unknown = manifest.keys - %w[nodes area]
  abort "Unknown keys in #{manifest_path}: #{unknown.join(', ')}" if unknown.any?

  nodes = Array(manifest['nodes'])
  area = Array(manifest['area'])
  abort "Nothing to dump in #{manifest_path}" if nodes.empty? && area.empty?

  datasets = Atlas::Dataset.all
    .select { |dataset| dataset.enabled && dataset.enabled[:etengine] }
    .sort_by(&:key)

  records = datasets.map.with_index(1) do |dataset, index|
    record = { 'area_code' => dataset.key.to_s }

    # Calculating the graph takes a few seconds per dataset, so only when nodes are asked for.
    if nodes.any?
      graph = Atlas::Runner.new(dataset).calculate

      record['nodes'] = nodes.to_h do |key|
        node = graph.node(key.to_sym) || abort("#{dataset.key}: no node #{key}")
        [key, node.get(:demand)&.to_f]
      end
    end

    if area.any?
      record['area'] = area.to_h do |key|
        abort("#{dataset.key}: no area attribute #{key}") unless dataset.respond_to?(key)
        [key, dataset.public_send(key)]
      end
    end

    puts "(#{index}/#{datasets.length})" if (index % 25).zero? || index == datasets.length

    record
  end

  output_path = File.join(
    File.dirname(manifest_path), "#{File.basename(manifest_path, '.*')}.jsonl"
  )

  File.open(output_path, 'w') do |file|
    records.each { |record| file.puts(JSON.generate(record)) }
  end

  puts "Wrote #{records.length} datasets to #{output_path}"
end
