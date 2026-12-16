import { Module } from '@nestjs/common';
import { OllamaModule } from '../ai/ollama.module';
import { KnowledgeService } from './knowledge.service';

@Module({
  imports: [OllamaModule],
  providers: [KnowledgeService],
  exports: [KnowledgeService],
})
export class KnowledgeModule {}
