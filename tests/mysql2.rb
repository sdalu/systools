# frozen_string_literal: true

# A stand-in for the mysql2 gem, which the mail-reports tests reach
# through RUBYLIB=tests: what the tool asks of the database is held to
# what MariaDB would do with the tool's own schema.
#
# The tables are read from the CREATE TABLE statements of the file
# $MYSQL2_STUB_SCHEMA (mail-reports schema), their columns, UNIQUE keys
# and foreign keys enforced; the rows live in the JSON file
# $MYSQL2_STUB_DB, written on COMMIT only, so that a ROLLBACK leaves
# nothing.  Each connection appends its options to $MYSQL2_STUB_DB.log.
# With $MYSQL2_STUB_DOWN set, connecting raises Mysql2::Error, as a
# server that is down does; with $MYSQL2_STUB_LOST set, every insert
# raises the error of a connection lost mid-query (2013).  query takes
# the transaction statements
# alone: anything carrying a value has to be prepared and bound.

require "json"

module Mysql2
    class Error < StandardError
        attr_reader :error_number

        def initialize(message = nil, error_number = nil)
            super(message)
            @error_number = error_number
        end
    end

    # The tables of a schema file: columns, unique keys, foreign keys.
    module Schema
        Table   = Data.define(:columns, :unique, :references)
        CREATE  = /CREATE TABLE IF NOT EXISTS \w+\.(\w+) \((.*?)\n\) /m
        FOREIGN = /\AFOREIGN KEY \((\w+)\) REFERENCES \w+\.(\w+)/

        def self.load(path)
            File.read(path).scan(CREATE).to_h { |name, body| [name, table(body)] }
        end

        def self.table(body)
            lines = body.lines.map(&:strip)
            Table.new(
                columns: lines.filter_map { it[/\A([a-z_]+) [A-Z]/, 1] },
                unique: lines.filter_map { it[/\AUNIQUE KEY \w+ \((.*)\)/, 1] }
                             .map { it.split(", ") },
                references: lines.filter_map { it.match(FOREIGN)&.captures }
            )
        end
    end

    class Client
        def initialize(default_file: nil, default_group: nil, **options)
            if ENV["MYSQL2_STUB_DOWN"]
                raise Error.new("Can't connect to local server (stub: down)",
                                2002)
            end

            @path   = ENV.fetch("MYSQL2_STUB_DB")
            @schema = Schema.load(ENV.fetch("MYSQL2_STUB_SCHEMA"))
            File.open("#{@path}.log", "a") do |log|
                log.puts "connect default_file=#{default_file} " \
                         "default_group=#{default_group} #{options}"
            end
            @open = nil
        end

        def query(sql)
            case sql
            when "START TRANSACTION" then @open = data
            when "COMMIT" then save(@open).then { @open = nil }
            when "ROLLBACK" then @open = nil
            else raise Error, "stub: query given a statement: #{sql}"
            end
            nil
        end

        def prepare(sql) = Statement.new(self, sql)

        def close = nil

        def insert(table, columns, values, ignore)
            if ENV["MYSQL2_STUB_LOST"]
                raise Error.new("Lost connection to server during query " \
                                "(stub)", 2013)
            end

            rows = @open || data
            outcome = add(rows, table, columns.zip(values).to_h, ignore)
            save(rows) unless @open
            outcome
        end

        private

        def data
            File.exist?(@path) ? JSON.parse(File.read(@path)) : {}
        end

        def save(rows) = File.write(@path, JSON.generate(rows))

        def add(rows, table, row, ignore)
            spec = @schema[table] or raise Error, "stub: no table #{table}"
            unknown = row.keys - spec.columns
            raise Error, "stub: #{table} lacks #{unknown.join(", ")}" if
                unknown.any?

            check_references(rows, spec, row)
            list = rows[table] ||= []
            return [0, 0] if taken?(list, spec, row, ignore)

            row = { "id" => list.size + 1, **row }
            list << row
            [1, row["id"]]
        end

        def taken?(list, spec, row, ignore)
            clash = spec.unique.any? do |key|
                list.any? { |old| key.all? { old[it] == row[it] } }
            end
            raise Error, "stub: Duplicate entry" if clash && !ignore

            clash
        end

        def check_references(rows, spec, row)
            spec.references.each do |column, parent|
                next if (rows[parent] || []).any? { it["id"] == row[column] }

                raise Error, "stub: no #{parent} for #{column}"
            end
        end
    end

    class Statement
        INSERT = /\AINSERT\ (IGNORE\ )?INTO\ mailreports\.(\w+)
                  \ \(([^)]*)\)\ VALUES\ \(([?,\ ]*)\)\z/x

        attr_reader :affected_rows, :last_id

        def initialize(client, sql)
            match = INSERT.match(sql) or raise Error, "stub: no such SQL: #{sql}"
            @client  = client
            @ignore  = !match[1].nil?
            @table   = match[2]
            @columns = match[3].split(", ")
            raise Error, "stub: placeholders do not match the columns" unless
                match[4].count("?") == @columns.size
        end

        def execute(*values)
            raise Error, "stub: #{values.size} values" unless
                values.size == @columns.size
            bad = values.reject { [NilClass, String, Integer].include?(it.class) }
            raise Error, "stub: cannot bind #{bad.first.class}" if bad.any?

            @affected_rows, @last_id = @client.insert(@table, @columns, values,
                                                      @ignore)
            nil
        end

        def close = nil
    end
end
