# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'active_support/core_ext/object/blank'
require 'capistrano/ops/rails/lib/tasks/pg/postgres_helper'

RSpec.describe PostgresHelper do
  let(:host) do
    Class.new do
      include PostgresHelper

      attr_reader :commands

      def initialize(result)
        @result = result
        @commands = []
      end

      def system(command)
        @commands << command
        @result
      end
    end
  end

  let(:settings) do
    {
      database: 'app_development',
      username: 'app',
      password: 'secret',
      hostname: 'localhost',
      portnumber: 5432,
      backup_path: File.join(@tmp, 'backups')
    }
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @tmp = dir
      Dir.chdir(dir) { example.run }
    end
  end

  def write_dump(name, mtime)
    path = File.join(@tmp, 'backups', name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, '-- dump')
    File.utime(mtime, mtime, path)
    path
  end

  describe '#find_dump' do
    it 'returns the most recently written dump when no name is given' do
      write_dump('app_100.dump', Time.at(100))
      newest = write_dump('app_300.dump', Time.at(300))
      write_dump('app_200.dump', Time.at(200))

      expect(host.new(true).find_dump(settings[:backup_path])).to eq(newest)
    end

    it 'ignores files that are not dumps' do
      dump = write_dump('app_100.dump', Time.at(100))
      write_dump('notes.txt', Time.at(500))

      expect(host.new(true).find_dump(settings[:backup_path], '')).to eq(dump)
    end

    it 'resolves a dump name inside the backup path' do
      older = write_dump('app_100.dump', Time.at(100))
      write_dump('app_200.dump', Time.at(200))

      expect(host.new(true).find_dump(settings[:backup_path], 'app_100.dump')).to eq(older)
    end

    it 'accepts a path relative to the working directory' do
      FileUtils.mkdir_p('pulled')
      File.write('pulled/prod.dump', '-- dump')

      expect(host.new(true).find_dump(settings[:backup_path], 'pulled/prod.dump')).to eq('pulled/prod.dump')
    end

    it 'returns nil when the named dump does not exist' do
      write_dump('app_100.dump', Time.at(100))

      expect(host.new(true).find_dump(settings[:backup_path], 'missing.dump')).to be_nil
    end

    it 'returns nil when the backup path has no dumps' do
      expect(host.new(true).find_dump(settings[:backup_path])).to be_nil
    end
  end

  describe '#restore_cmd' do
    subject(:command) { host.new(true).restore_cmd(settings, '/var/backups/my app.dump') }

    it 'connects with the configured database settings' do
      expect(command).to include("export PGPASSWORD='secret'")
      expect(command).to include(' -d app_development -U app -h localhost -p 5432 ')
    end

    it 'stops on the first error and wraps the whole restore in one transaction' do
      expect(command).to include('psql -v ON_ERROR_STOP=1 --single-transaction')
    end

    it 'resets the public schema before loading the dump' do
      reset = command.index("-c 'DROP SCHEMA IF EXISTS public CASCADE' -c 'CREATE SCHEMA public'")

      expect(reset).not_to be_nil
      expect(reset).to be < command.index(' -f ')
    end

    it 'shell-escapes the dump path' do
      expect(command).to end_with('-f /var/backups/my\ app.dump')
    end

    it 'omits connection options that are not configured' do
      command = host.new(true).restore_cmd({ database: 'app_development' }, 'a.dump')

      expect(command).to include(' -d app_development ')
      expect(command).not_to include(' -U ', ' -h ', ' -p ')
    end
  end

  describe '#restore_database' do
    it 'restores the newest dump and reports success' do
      dump = write_dump('app_200.dump', Time.at(200))
      instance = host.new(true)

      expect { expect(instance.restore_database(settings)).to be(true) }
        .to output(/Restore finished: app_development restored from app_200.dump/).to_stdout
      expect(instance.commands).to eq([instance.restore_cmd(settings, dump)])
    end

    it 'reports a failed restore' do
      write_dump('app_200.dump', Time.at(200))
      instance = host.new(false)

      expect { expect(instance.restore_database(settings)).to be(false) }
        .to output(/Restore failed: app_development was left unchanged/).to_stdout
    end

    it 'lists the available dumps and runs nothing when the named dump is missing' do
      write_dump('app_100.dump', Time.at(100))
      write_dump('app_200.dump', Time.at(200))
      instance = host.new(true)

      expect { expect(instance.restore_database(settings, 'missing.dump')).to be(false) }
        .to output(/dump missing.dump not found\nAvailable dumps in .+:\n  app_200.dump\n  app_100.dump\n/).to_stdout
      expect(instance.commands).to be_empty
    end

    it 'runs nothing when there is no dump to restore' do
      instance = host.new(true)

      expect { expect(instance.restore_database(settings)).to be(false) }
        .to output(/no dump found in /).to_stdout
      expect(instance.commands).to be_empty
    end
  end
end
