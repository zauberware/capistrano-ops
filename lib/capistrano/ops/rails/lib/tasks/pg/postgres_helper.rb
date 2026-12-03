# frozen_string_literal: true

require 'shellwords'

module PostgresHelper
  def configs
    @configs ||= {
      database: Rails.configuration.database_configuration[Rails.env]['database'],
      username: Rails.configuration.database_configuration[Rails.env]['username'],
      password: Rails.configuration.database_configuration[Rails.env]['password'],
      hostname: Rails.configuration.database_configuration[Rails.env]['host'],
      portnumber: Rails.configuration.database_configuration[Rails.env]['port'],
      backup_path: Rails.root.join(Rails.env.development? ? 'tmp/backups' : '../../shared/backups').to_s,
      backups_enabled: Rails.env.production? || ENV['BACKUPS_ENABLED'] == 'true',
      external_backup: Rails.env.production? || ENV['EXTERNAL_BACKUP_ENABLED'] == 'true',
      filename: "#{Rails.configuration.database_configuration[Rails.env]['database']}_#{Time.now.to_i}.dump"
    }
  end

  def title
    ENV['DEFAULT_URL'] || "#{Rails.env} Backup"
  end

  def content(result, settings = {})
    database = settings[:database]
    backup_path = settings[:backup_path]
    filename = settings[:filename]

    messages = []
    if result
      messages << "Backup of #{database} successfully finished at #{Time.now}"
      messages << "Backup path:`#{backup_path}/#{filename}`"
    else
      messages << "Backup of #{database} failed at #{Time.now}"
    end
    messages.join("\n")
  end

  def dump_cmd(settings = {})
    hostname = settings[:hostname]
    database = settings[:database]
    username = settings[:username]
    password = settings[:password]
    portnumber = settings[:portnumber]
    backup_path = settings[:backup_path]

    date = Time.now.to_i
    options = []
    options << " -d #{database}" if database.present?
    options << " -U #{username}" if username.present?
    options << " -h #{hostname}" if hostname.present?
    options << " -p #{portnumber}" if portnumber.present?

    filename = "#{database}_#{date}.dump"

    commandlist = []
    commandlist << "export PGPASSWORD='#{password}'"
    commandlist << "cd #{backup_path}"
    commandlist << "pg_dump --no-acl --no-owner #{options.join} > #{filename}"
    commandlist.join(' && ')
  end

  def dump_files(backup_path)
    Dir.glob(File.join(backup_path, '*.dump')).sort_by { |f| [File.mtime(f), f] }.reverse
  end

  def find_dump(backup_path, name = nil)
    return dump_files(backup_path).first if name.blank?

    [name, File.join(backup_path, name)].find { |path| File.file?(path) }
  end

  def restore_cmd(settings, dump_file)
    options = []
    options << " -d #{settings[:database]}" if settings[:database].present?
    options << " -U #{settings[:username]}" if settings[:username].present?
    options << " -h #{settings[:hostname]}" if settings[:hostname].present?
    options << " -p #{settings[:portnumber]}" if settings[:portnumber].present?

    # pg:dump writes plain SQL without DROP statements, so the public schema is reset first;
    # --single-transaction rolls that reset back if any statement of the dump fails.
    commandlist = []
    commandlist << "export PGPASSWORD='#{settings[:password]}'"
    commandlist << "psql -v ON_ERROR_STOP=1 --single-transaction --quiet --output=/dev/null#{options.join} " \
                   "-c 'SET client_min_messages TO warning' -c 'DROP SCHEMA IF EXISTS public CASCADE' -c 'CREATE SCHEMA public' " \
                   "-f #{Shellwords.escape(dump_file)}"
    commandlist.join(' && ')
  end

  def restore_database(settings, name = nil)
    backup_path = settings[:backup_path]
    database = settings[:database]
    dump_file = find_dump(backup_path, name)

    if dump_file.nil?
      puts(name.present? ? "restore: dump #{name} not found" : "restore: no dump found in #{backup_path}")
      available = dump_files(backup_path)
      puts "Available dumps in #{backup_path}:", *available.map { |f| "  #{File.basename(f)}" } if available.any?
      return false
    end

    puts "Restoring #{dump_file} into #{database}..."
    result = system(restore_cmd(settings, dump_file))
    puts result ? "Restore finished: #{database} restored from #{File.basename(dump_file)}" : "Restore failed: #{database} was left unchanged"
    result
  end

  def size_str(size)
    units = %w[B KB MB GB TB]
    e = (Math.log(size) / Math.log(1024)).floor
    s = format('%.2f', size.to_f / (1024**e))
    s.sub(/\.?0*$/, units[e])
  end
end
